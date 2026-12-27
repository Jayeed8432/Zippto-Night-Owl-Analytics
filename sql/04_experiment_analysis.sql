-- Run after 01_data_quality_checks.sql and 02_unit_economics.sql in the same
-- DuckDB connection. All experiment rates use the original 42,000 assigned
-- users as denominators, including assigned users with zero night activity.
-- Experiment-arm CM includes delivered CM and cancelled store-cost shares;
-- zero-order store-night overhead stays outside arm CM and is reconciled once
-- at the full-operation level.

CREATE OR REPLACE TEMP VIEW experiment_group_summary AS
WITH
assignment_counts AS (
    SELECT
        LOWER(experiment_group) AS experiment_group,
        COUNT(DISTINCT customer_id) AS assigned_users
    FROM experiment_assignments
    GROUP BY LOWER(experiment_group)
),
delivered_by_customer AS (
    SELECT
        customer_id,
        COUNT(*) AS delivered_night_orders,
        SUM(gmv) AS delivered_gmv,
        SUM(net_revenue) AS net_revenue,
        SUM(contribution_margin) AS delivered_contribution_margin
    FROM delivered_order_economics
    WHERE is_night AND night_enabled
    GROUP BY customer_id
),
genuine_by_customer AS (
    SELECT
        customer_id,
        COUNT(*) AS genuine_night_orders
    FROM observation_orders
    WHERE status IN ('DELIVERED', 'CANCELLED')
      AND is_night
      AND night_enabled
    GROUP BY customer_id
),
cancelled_cost_by_customer AS (
    SELECT
        customer_id,
        SUM(cancelled_store_night_cost_share) AS cancelled_store_cost_share
    FROM cancelled_store_night_cost_shares
    GROUP BY customer_id
),
arm_population AS (
    SELECT
        assignment.customer_id,
        LOWER(assignment.experiment_group) AS experiment_group,
        COALESCE(delivered.delivered_night_orders, 0) AS delivered_night_orders,
        COALESCE(genuine.genuine_night_orders, 0) AS genuine_night_orders,
        COALESCE(delivered.delivered_gmv, 0) AS delivered_gmv,
        COALESCE(delivered.net_revenue, 0) AS net_revenue,
        COALESCE(delivered.delivered_contribution_margin, 0)
            AS delivered_contribution_margin,
        COALESCE(cancelled.cancelled_store_cost_share, 0)
            AS cancelled_store_cost_share
    FROM experiment_assignments AS assignment
    LEFT JOIN delivered_by_customer AS delivered USING (customer_id)
    LEFT JOIN genuine_by_customer AS genuine USING (customer_id)
    LEFT JOIN cancelled_cost_by_customer AS cancelled USING (customer_id)
),
arm_summary AS (
    SELECT
        experiment_group,
        COUNT(DISTINCT customer_id) AS assigned_users,
        SUM(delivered_night_orders) AS delivered_night_orders,
        SUM(genuine_night_orders) AS genuine_night_orders,
        COUNT(*) FILTER (WHERE genuine_night_orders > 0) AS users_with_genuine_night_order,
        SUM(delivered_gmv) AS delivered_gmv,
        SUM(net_revenue) AS net_revenue,
        SUM(delivered_contribution_margin) AS delivered_contribution_margin,
        SUM(cancelled_store_cost_share) AS cancelled_store_cost_share
    FROM arm_population
    GROUP BY experiment_group
)
SELECT
    assignment_counts.experiment_group,
    assignment_counts.assigned_users,
    COALESCE(arm_summary.delivered_night_orders, 0) AS delivered_night_orders,
    COALESCE(arm_summary.genuine_night_orders, 0) AS genuine_night_orders,
    COALESCE(arm_summary.users_with_genuine_night_order, 0)
        AS users_with_genuine_night_order,
    COALESCE(arm_summary.delivered_gmv, 0) AS delivered_gmv,
    COALESCE(arm_summary.net_revenue, 0) AS net_revenue,
    COALESCE(arm_summary.delivered_contribution_margin, 0)
        AS delivered_contribution_margin,
    COALESCE(arm_summary.cancelled_store_cost_share, 0)
        AS cancelled_store_cost_share,
    COALESCE(arm_summary.delivered_contribution_margin, 0)
        - COALESCE(arm_summary.cancelled_store_cost_share, 0)
        AS experiment_contribution_margin,
    COALESCE(arm_summary.delivered_night_orders, 0)::DOUBLE
        / NULLIF(assignment_counts.assigned_users, 0)
        AS delivered_orders_per_assigned_user,
    COALESCE(arm_summary.genuine_night_orders, 0)::DOUBLE
        / NULLIF(assignment_counts.assigned_users, 0)
        AS genuine_orders_per_assigned_user,
    COALESCE(arm_summary.users_with_genuine_night_order, 0)::DOUBLE
        / NULLIF(assignment_counts.assigned_users, 0)
        AS genuine_night_conversion_rate,
    COALESCE(arm_summary.net_revenue, 0)::DOUBLE
        / NULLIF(assignment_counts.assigned_users, 0)
        AS net_revenue_per_assigned_user,
    (
        COALESCE(arm_summary.delivered_contribution_margin, 0)
        - COALESCE(arm_summary.cancelled_store_cost_share, 0)
    ) / NULLIF(assignment_counts.assigned_users, 0)
        AS contribution_margin_per_assigned_user
FROM assignment_counts
LEFT JOIN arm_summary USING (experiment_group);

CREATE OR REPLACE TEMP VIEW experiment_cost_reconciliation AS
WITH group_allocations AS (
    SELECT
        COALESCE(LOWER(assignment.experiment_group), 'unassigned') AS experiment_group,
        SUM(delivered.allocated_night_store_cost) AS delivered_store_cost_allocation,
        SUM(delivered.contribution_margin) AS delivered_contribution_margin
    FROM delivered_order_economics AS delivered
    LEFT JOIN experiment_assignments AS assignment USING (customer_id)
    WHERE delivered.is_night AND delivered.night_enabled
    GROUP BY COALESCE(LOWER(assignment.experiment_group), 'unassigned')
),
cancelled_allocations AS (
    SELECT
        COALESCE(LOWER(assignment.experiment_group), 'unassigned') AS experiment_group,
        SUM(cancelled.cancelled_store_night_cost_share) AS cancelled_store_cost_allocation
    FROM cancelled_store_night_cost_shares AS cancelled
    LEFT JOIN experiment_assignments AS assignment USING (customer_id)
    GROUP BY COALESCE(LOWER(assignment.experiment_group), 'unassigned')
),
all_groups AS (
    SELECT experiment_group FROM group_allocations
    UNION
    SELECT experiment_group FROM cancelled_allocations
),
grid_summary AS (
    SELECT
        COUNT(*) AS eligible_store_nights,
        SUM(store_night_cost) AS full_store_night_cost,
        SUM(zero_order_store_night_cost) AS zero_order_store_night_cost
    FROM store_night_grid
)
SELECT
    all_groups.experiment_group,
    COALESCE(group_allocations.delivered_store_cost_allocation, 0)
        AS delivered_store_cost_allocation,
    COALESCE(group_allocations.delivered_contribution_margin, 0)
        AS delivered_contribution_margin,
    COALESCE(cancelled_allocations.cancelled_store_cost_allocation, 0)
        AS cancelled_store_cost_allocation,
    COALESCE(group_allocations.delivered_store_cost_allocation, 0)
        + COALESCE(cancelled_allocations.cancelled_store_cost_allocation, 0)
        AS total_order_allocated_store_cost,
    grid_summary.eligible_store_nights,
    grid_summary.full_store_night_cost,
    grid_summary.zero_order_store_night_cost
FROM all_groups
CROSS JOIN grid_summary
LEFT JOIN group_allocations USING (experiment_group)
LEFT JOIN cancelled_allocations USING (experiment_group);

-- Test two-proportion difference in genuine night conversion with a
-- Wald 95% CI and two-sided normal-approximation p-value. The exact chi-square
-- test can be run in an analytical notebook; this SQL approximation is labeled.
CREATE OR REPLACE TEMP VIEW experiment_conversion_test AS
WITH group_rates AS (
    SELECT
        MAX(users_with_genuine_night_order) FILTER (
            WHERE experiment_group = 'free_delivery'
        ) AS free_converters,
        MAX(assigned_users) FILTER (
            WHERE experiment_group = 'free_delivery'
        ) AS free_users,
        MAX(users_with_genuine_night_order) FILTER (
            WHERE experiment_group = 'control'
        ) AS control_converters,
        MAX(assigned_users) FILTER (
            WHERE experiment_group = 'control'
        ) AS control_users
    FROM experiment_group_summary
),
calculated AS (
    SELECT
        free_converters::DOUBLE / NULLIF(free_users, 0) AS free_rate,
        control_converters::DOUBLE / NULLIF(control_users, 0) AS control_rate,
        (free_converters::DOUBLE / NULLIF(free_users, 0))
            - (control_converters::DOUBLE / NULLIF(control_users, 0))
            AS absolute_conversion_difference,
        SQRT(
            (free_converters::DOUBLE / NULLIF(free_users, 0))
                * (1 - free_converters::DOUBLE / NULLIF(free_users, 0))
                / NULLIF(free_users, 0)
            + (control_converters::DOUBLE / NULLIF(control_users, 0))
                * (1 - control_converters::DOUBLE / NULLIF(control_users, 0))
                / NULLIF(control_users, 0)
        ) AS standard_error
    FROM group_rates
),
scaled AS (
    SELECT
        *,
        ABS(absolute_conversion_difference / NULLIF(standard_error, 0))
            / SQRT(2) AS z_scaled,
        1 / (1 + 0.3275911
            * ABS(absolute_conversion_difference / NULLIF(standard_error, 0))
            / SQRT(2)) AS approximation_t
    FROM calculated
)
SELECT
    absolute_conversion_difference,
    standard_error,
    absolute_conversion_difference - 1.96 * standard_error AS ci_95_lower,
    absolute_conversion_difference + 1.96 * standard_error AS ci_95_upper,
    ((((1.061405429 * approximation_t - 1.453152027)
        * approximation_t + 1.421413741) * approximation_t
        - 0.284496736) * approximation_t + 0.254829592)
        * approximation_t * EXP(-POWER(z_scaled, 2)) AS two_sided_p_value
FROM scaled;

-- Main experiment results, store-night cost reconciliation, and automated
-- scope checks. Zero-order overhead is reported separately, never assigned
-- to an experiment arm and never double-counted in its contribution margin.
WITH report AS (
    SELECT
        'Experiment performance' AS section,
        CASE WHEN experiment_group = 'control' THEN 'Control' ELSE 'Free Delivery' END AS segment,
        'Assigned users' AS metric,
        CAST(assigned_users AS VARCHAR) AS value,
        'Original assignment population; includes zero-order users.' AS note
    FROM experiment_group_summary

    UNION ALL
    SELECT 'Experiment performance', CASE WHEN experiment_group = 'control' THEN 'Control' ELSE 'Free Delivery' END,
           'Genuine night orders per assigned user',
           CAST(ROUND(genuine_orders_per_assigned_user, 6) AS VARCHAR),
           CAST(genuine_night_orders AS VARCHAR) || ' delivered + cancelled night orders / '
             || CAST(assigned_users AS VARCHAR) || ' assigned users.'
    FROM experiment_group_summary

    UNION ALL
    SELECT 'Experiment performance', CASE WHEN experiment_group = 'control' THEN 'Control' ELSE 'Free Delivery' END,
           'Delivered night orders per assigned user',
           CAST(ROUND(delivered_orders_per_assigned_user, 6) AS VARCHAR),
           CAST(delivered_night_orders AS VARCHAR) || ' delivered night orders / '
             || CAST(assigned_users AS VARCHAR) || ' assigned users.'
    FROM experiment_group_summary

    UNION ALL
    SELECT 'Experiment performance', CASE WHEN experiment_group = 'control' THEN 'Control' ELSE 'Free Delivery' END,
           'Genuine night conversion rate',
           CAST(ROUND(100.0 * genuine_night_conversion_rate, 4) AS VARCHAR) || '%',
           CAST(users_with_genuine_night_order AS VARCHAR) || ' assigned users with >=1 '
             || 'genuine night order / all assigned users.'
    FROM experiment_group_summary

    UNION ALL
    SELECT 'Experiment performance', 'Free Delivery vs Control',
           'Genuine night orders/user relative lift',
           CAST(ROUND(100.0 * (
               MAX(genuine_orders_per_assigned_user) FILTER (
                   WHERE experiment_group = 'free_delivery'
               ) / NULLIF(MAX(genuine_orders_per_assigned_user) FILTER (
                   WHERE experiment_group = 'control'
               ), 0) - 1
           ), 4) AS VARCHAR) || '%',
           'Genuine (delivered + cancelled) night orders; full assigned-user denominators.'
    FROM experiment_group_summary

    UNION ALL
    SELECT 'Experiment performance', 'Free Delivery vs Control',
           'Delivered night orders/user relative lift',
           CAST(ROUND(100.0 * (
               MAX(delivered_orders_per_assigned_user) FILTER (
                   WHERE experiment_group = 'free_delivery'
               ) / NULLIF(MAX(delivered_orders_per_assigned_user) FILTER (
                   WHERE experiment_group = 'control'
               ), 0) - 1
           ), 4) AS VARCHAR) || '%',
           'Delivered night orders; full assigned-user denominators.'
    FROM experiment_group_summary

    UNION ALL
    SELECT 'Experiment performance', 'Free Delivery vs Control',
           'Night conversion difference (Free Delivery - Control)',
           CAST(ROUND(100.0 * absolute_conversion_difference, 4) AS VARCHAR) || ' pp',
           '95% Wald CI: [' || CAST(ROUND(100.0 * ci_95_lower, 4) AS VARCHAR)
             || ', ' || CAST(ROUND(100.0 * ci_95_upper, 4) AS VARCHAR)
             || '] pp; two-sided normal-approximation p='
             || CAST(ROUND(two_sided_p_value, 6) AS VARCHAR) || '.'
    FROM experiment_conversion_test

    UNION ALL
    SELECT 'Experiment performance', CASE WHEN experiment_group = 'control' THEN 'Control' ELSE 'Free Delivery' END,
           'Net revenue per assigned user',
           CAST(ROUND(net_revenue_per_assigned_user, 2) AS VARCHAR),
           'Net revenue = gross margin rate x (GMV - discount) + recorded delivery fee.'
    FROM experiment_group_summary

    UNION ALL
    SELECT 'Experiment performance', CASE WHEN experiment_group = 'control' THEN 'Control' ELSE 'Free Delivery' END,
           'Contribution margin per assigned user',
           CAST(ROUND(contribution_margin_per_assigned_user, 6) AS VARCHAR),
           'Delivered-order CM less cancelled store-night cost shares; zero-order overhead excluded.'
    FROM experiment_group_summary

    UNION ALL
    SELECT 'Experiment performance', CASE WHEN experiment_group = 'control' THEN 'Control' ELSE 'Free Delivery' END,
           'Delivered contribution margin',
           CAST(ROUND(delivered_contribution_margin, 2) AS VARCHAR),
           'Includes delivered rider, packaging, and delivered store-night cost shares.'
    FROM experiment_group_summary

    UNION ALL
    SELECT 'Experiment performance', CASE WHEN experiment_group = 'control' THEN 'Control' ELSE 'Free Delivery' END,
           'Cancelled store-night cost share',
           CAST(ROUND(cancelled_store_cost_share, 2) AS VARCHAR),
           'Cancelled orders receive their genuine-order-proportional store-night share only.'
    FROM experiment_group_summary

    UNION ALL
    SELECT 'Store-night allocation by experiment group', CASE WHEN experiment_group = 'control' THEN 'Control' WHEN experiment_group = 'free_delivery' THEN 'Free Delivery' ELSE 'Unassigned' END,
           'Delivered store-cost allocation',
           CAST(ROUND(delivered_store_cost_allocation, 2) AS VARCHAR),
           'Allocation uses complete genuine night-order counts; independent of cohort or query filters.'
    FROM experiment_cost_reconciliation

    UNION ALL
    SELECT 'Store-night allocation by experiment group', CASE WHEN experiment_group = 'control' THEN 'Control' WHEN experiment_group = 'free_delivery' THEN 'Free Delivery' ELSE 'Unassigned' END,
           'Cancelled store-cost allocation',
           CAST(ROUND(cancelled_store_cost_allocation, 2) AS VARCHAR),
           'Allocation uses complete genuine night-order counts; independent of cohort or query filters.'
    FROM experiment_cost_reconciliation

    UNION ALL
    SELECT 'Full-operation reconciliation', 'All night-enabled stores',
           'Eligible store-nights',
           CAST(COUNT(*) AS VARCHAR),
           'Expected validated scope: 56 nights x 16 stores.'
    FROM store_night_grid

    UNION ALL
    SELECT 'Full-operation reconciliation', 'All night-enabled stores',
           'Full store-night cost',
           CAST(ROUND(SUM(store_night_cost), 2) AS VARCHAR),
           'Charged once for all eligible store-nights; reconciles with M2.'
    FROM store_night_grid

    UNION ALL
    SELECT 'Full-operation reconciliation', 'All night-enabled stores',
           'Zero-order store-night overhead',
           CAST(ROUND(SUM(zero_order_store_night_cost), 2) AS VARCHAR),
           CAST(COUNT(*) FILTER (WHERE genuine_night_orders = 0) AS VARCHAR)
             || ' zero-order store-nights; excluded from arm CM and included once in full operation.'
    FROM store_night_grid

    UNION ALL
    SELECT 'Full-operation reconciliation', 'All night-enabled stores',
           'Arm allocations + zero-order overhead minus full cost',
           CAST(ROUND(
               COALESCE((
                   SELECT SUM(total_order_allocated_store_cost)
                   FROM experiment_cost_reconciliation
               ), 0) + SUM(zero_order_store_night_cost) - SUM(store_night_cost),
               2
           ) AS VARCHAR),
           'Should be zero; includes unassigned night-order allocations if present.'
    FROM store_night_grid

    UNION ALL
    SELECT 'Validation', 'Observation window',
           'Eligible store-night count check',
           CASE WHEN COUNT(*) = 896 THEN 'PASS' ELSE 'FAIL' END,
           'Observed ' || CAST(COUNT(*) AS VARCHAR) || '; expected 896.'
    FROM store_night_grid

    UNION ALL
    SELECT 'Validation', 'Observation window',
           'Full store-night cost check',
           CASE WHEN ABS(SUM(store_night_cost) - 2060800) < 0.01
                THEN 'PASS' ELSE 'FAIL' END,
           'Observed ₹' || CAST(ROUND(SUM(store_night_cost), 2) AS VARCHAR)
             || '; expected ₹2,060,800.'
    FROM store_night_grid

    UNION ALL
    SELECT 'Validation', 'M2 reconciliation',
           'Dashboard full-period night operating CM',
           CASE WHEN ABS(
               (
                   SELECT SUM(delivered_contribution_margin)
                       - SUM(cancelled_store_cost_allocation)
                       - MAX(zero_order_store_night_cost)
                   FROM experiment_cost_reconciliation
               )
               - (SELECT full_night_operating_cm FROM m2_operating_summary)
           ) < 0.01 THEN 'PASS' ELSE 'FAIL' END,
           'Experiment-group plus unassigned delivered CM, less cancelled shares and zero-order overhead, must equal M2.'
)
SELECT section, segment, metric, value, note
FROM report
ORDER BY section, segment, metric;
