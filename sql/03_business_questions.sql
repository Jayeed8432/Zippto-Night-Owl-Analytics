-- Run after 01_data_quality_checks.sql and 02_unit_economics.sql in the same
-- DuckDB connection. Business metrics use cleaned orders and delivered status
-- unless a question explicitly calls for genuine (delivered + cancelled)
-- activity. Night is [00:00, 04:00) IST.

CREATE OR REPLACE TEMP VIEW q9_refund_rates AS
WITH
raw_original_duplicate_ids AS (
    SELECT order_id AS base_order_id
    FROM raw_orders
    WHERE status <> 'REFUNDED'
      AND order_id IS NOT NULL
    GROUP BY order_id
    HAVING COUNT(*) > 1
),
ambiguous_refund_bases AS (
    SELECT DISTINCT REGEXP_REPLACE(refund.order_id, '-R$', '') AS base_order_id
    FROM business_orders AS refund
    INNER JOIN raw_original_duplicate_ids AS duplicate
        ON duplicate.base_order_id = REGEXP_REPLACE(refund.order_id, '-R$', '')
    WHERE refund.status = 'REFUNDED'
),
period_delivered AS (
    SELECT *
    FROM observation_orders
    WHERE status = 'DELIVERED'
),
period_refund_links AS (
    SELECT
        original.order_id AS base_order_id,
        original.is_night,
        -refund.gmv AS refund_gmv,
        ambiguous.base_order_id IS NOT NULL AS is_ambiguous
    FROM business_orders AS refund
    INNER JOIN period_delivered AS original
        ON original.order_id = REGEXP_REPLACE(refund.order_id, '-R$', '')
    LEFT JOIN ambiguous_refund_bases AS ambiguous
        ON ambiguous.base_order_id = original.order_id
    WHERE refund.status = 'REFUNDED'
),
band_denominators AS (
    SELECT is_night, SUM(gmv) AS delivered_gmv
    FROM period_delivered
    GROUP BY is_night
)
SELECT
    denominator.is_night,
    denominator.delivered_gmv,
    COALESCE(SUM(link.refund_gmv), 0) AS refund_gmv_including_ambiguous,
    COALESCE(SUM(link.refund_gmv) FILTER (WHERE NOT link.is_ambiguous), 0)
        AS refund_gmv_excluding_ambiguous,
    COUNT(DISTINCT link.base_order_id) FILTER (WHERE link.is_ambiguous)
        AS ambiguous_base_ids
FROM band_denominators AS denominator
LEFT JOIN period_refund_links AS link USING (is_night)
GROUP BY denominator.is_night, denominator.delivered_gmv;

CREATE OR REPLACE TEMP VIEW q12_metrics AS
WITH assigned_metrics AS (
    SELECT
        LOWER(assignment.experiment_group) AS experiment_group,
        COUNT(DISTINCT assignment.customer_id) AS assigned_users,
        COUNT(*) FILTER (
            WHERE order_data.status = 'DELIVERED' AND order_data.is_night
        ) AS delivered_night_orders,
        COUNT(*) FILTER (
            WHERE order_data.status IN ('DELIVERED', 'CANCELLED')
              AND order_data.is_night
        ) AS genuine_night_orders
    FROM experiment_assignments AS assignment
    LEFT JOIN observation_orders AS order_data
        ON order_data.customer_id = assignment.customer_id
       AND order_data.night_enabled
    GROUP BY LOWER(assignment.experiment_group)
)
SELECT
    *,
    delivered_night_orders::DOUBLE / NULLIF(assigned_users, 0)
        AS delivered_orders_per_user,
    genuine_night_orders::DOUBLE / NULLIF(assigned_users, 0)
        AS genuine_orders_per_user
FROM assigned_metrics;

-- Q1: How many delivered orders are there after cleaning (all 16 weeks)?
SELECT
    'Q1' AS question,
    'Delivered orders, all cleaned weeks' AS metric,
    CAST(COUNT(*) AS VARCHAR) AS value,
    'Cleaned M1 dataset; delivered status only.' AS note
FROM business_orders
WHERE status = 'DELIVERED'

UNION ALL

-- Q2: Net GMV by city since launch. Refund rows are linked to the cleaned
-- original-order record for its city and launch-window attribution. As in the
-- notebook, this mapping is indicative where raw original IDs are duplicated.
SELECT
    'Q2',
    'Net GMV rank ' || CAST(ROW_NUMBER() OVER (ORDER BY SUM(amount) DESC) AS VARCHAR)
        || ': ' || city,
    CAST(ROUND(SUM(amount), 2) AS VARCHAR),
    'Ranked descending; delivered GMV plus linked negative refund GMV, 2026-09-28 onward.'
FROM (
    SELECT o.city, o.gmv AS amount
    FROM observation_orders AS o
    WHERE o.status = 'DELIVERED'
    UNION ALL
    SELECT original.city, refund.gmv AS amount
    FROM business_orders AS refund
    INNER JOIN business_orders AS original
        ON original.order_id = REGEXP_REPLACE(refund.order_id, '-R$', '')
       AND original.status = 'DELIVERED'
    WHERE refund.status = 'REFUNDED'
      AND original.created_at_ist >= TIMESTAMPTZ '2026-09-28 00:00:00+05:30'
      AND original.created_at_ist < TIMESTAMPTZ '2026-11-23 00:00:00+05:30'
) AS city_net_gmv
GROUP BY city

UNION ALL

-- Q3: Share of delivered orders since launch that are night orders.
SELECT
    'Q3',
    'Night share of delivered orders',
    CAST(ROUND(100.0 * COUNT(*) FILTER (WHERE is_night) / NULLIF(COUNT(*), 0), 4) AS VARCHAR)
        || '%',
    CAST(COUNT(*) FILTER (WHERE is_night) AS VARCHAR) || ' night orders / '
        || CAST(COUNT(*) AS VARCHAR) || ' delivered orders.'
FROM delivered_order_economics

UNION ALL

-- Q4: Night and day AOV, measured as delivered GMV per delivered order.
SELECT
    'Q4',
    CASE WHEN is_night THEN 'Night AOV (00:00-04:00 IST)' ELSE 'Day AOV (04:00-00:00 IST)' END,
    CAST(ROUND(AVG(gmv), 2) AS VARCHAR),
    CAST(COUNT(*) AS VARCHAR) || ' delivered orders; AOV is gross GMV/order.'
FROM delivered_order_economics
GROUP BY is_night

UNION ALL

-- Q5: On-time share among delivered orders with a recorded promised duration.
SELECT
    'Q5',
    CASE WHEN is_night THEN 'Night on-time delivery' ELSE 'Day on-time delivery' END,
    CAST(ROUND(
        100.0 * COUNT(*) FILTER (
            WHERE delivered_minutes IS NOT NULL
              AND promised_minutes IS NOT NULL
              AND delivered_minutes <= promised_minutes
        ) / NULLIF(COUNT(*) FILTER (
            WHERE delivered_minutes IS NOT NULL AND promised_minutes IS NOT NULL
        ), 0),
        4
    ) AS VARCHAR) || '%',
    CAST(COUNT(*) FILTER (
        WHERE delivered_minutes IS NOT NULL AND promised_minutes IS NOT NULL
    ) AS VARCHAR) || ' delivered orders with both duration fields.'
FROM delivered_order_economics
GROUP BY is_night

UNION ALL

-- Q6: Match M2's full operating night CM/order (including cancelled shares
-- and zero-order overhead) against day delivered-order CM/order. The separate
-- night delivered-only unit CM is reported for transparent cost attribution.
SELECT
    'Q6',
    'Full operating night CM per delivered night order',
    CAST(ROUND(full_night_operating_cm_per_delivered_order, 2) AS VARCHAR),
    'Includes delivered order CM, cancelled store-cost shares, and zero-order store-night cost.'
FROM m2_operating_summary

UNION ALL

SELECT
    'Q6',
    'Day delivered-order CM per delivered order',
    CAST(ROUND(day_delivered_cm_per_order, 2) AS VARCHAR),
    'Day delivered-order CM; no night store cost is allocated.'
FROM m2_operating_summary

UNION ALL

SELECT
    'Q6',
    'Night delivered-order CM per delivered night order (before cancelled/zero-order costs)',
    CAST(ROUND(
        delivered_night_order_cm / NULLIF(delivered_night_orders, 0), 2
    ) AS VARCHAR),
    'Delivered-order unit margin only; this is not full night operating CM.'
FROM m2_operating_summary

UNION ALL

-- Q7: City with the most negative full operating night CM per delivered order.
SELECT
    'Q7',
    'Most negative city night operating CM/order: ' || city,
    CAST(ROUND(full_night_operating_cm_per_delivered_order, 2) AS VARCHAR),
    'Includes cancelled cost shares and zero-order overhead assigned to store city.'
FROM night_city_operating_profitability
WHERE delivered_night_orders > 0
QUALIFY ROW_NUMBER() OVER (
    ORDER BY full_night_operating_cm_per_delivered_order ASC
) = 1

UNION ALL

-- Q8: Among customers with at least one delivered night order, the share with
-- at least two delivered night orders.
SELECT
    'Q8',
    'Night repeat rate',
    CAST(ROUND(
        100.0 * COUNT(*) FILTER (WHERE night_orders >= 2)
        / NULLIF(COUNT(*), 0), 4
    ) AS VARCHAR) || '%',
    CAST(COUNT(*) FILTER (WHERE night_orders >= 2) AS VARCHAR)
        || ' repeat customers / ' || CAST(COUNT(*) AS VARCHAR)
        || ' customers with at least one delivered night order.'
FROM (
    SELECT customer_id, COUNT(*) AS night_orders
    FROM delivered_order_economics
    WHERE is_night
    GROUP BY customer_id
) AS customer_night_frequency

UNION ALL

-- Q9: Refund GMV / delivered GMV by original order's time band. The
-- inclusion result uses the cleaned, deduplicated original-order mapping and
-- is indicative for the 58 ambiguous post-launch base IDs. The sensitivity
-- result excludes those bases rather than inventing a mapping.
SELECT
    'Q9',
    CASE WHEN is_night THEN 'Night refund rate including ambiguous links (indicative)'
         ELSE 'Day refund rate including ambiguous links (indicative)' END,
    CAST(ROUND(100.0 * refund_gmv_including_ambiguous
        / NULLIF(delivered_gmv, 0), 4) AS VARCHAR) || '%',
    'Refund GMV / delivered GMV; uses the cleaned original-order mapping.'
FROM q9_refund_rates

UNION ALL

SELECT
    'Q9',
    CASE WHEN is_night THEN 'Night refund rate excluding ambiguous links'
         ELSE 'Day refund rate excluding ambiguous links' END,
    CAST(ROUND(100.0 * refund_gmv_excluding_ambiguous
        / NULLIF(delivered_gmv, 0), 4) AS VARCHAR) || '%',
    CAST(ambiguous_base_ids AS VARCHAR)
        || ' ambiguous post-launch refund base IDs excluded for this time band; no arbitrary mappings.'
FROM q9_refund_rates

UNION ALL

SELECT
    'Q9',
    'Ambiguous post-launch refund base IDs',
    CAST(SUM(ambiguous_base_ids) AS VARCHAR),
    '58 ambiguous bases are shown by original-order time band in the sensitivity rows above.'
FROM q9_refund_rates

UNION ALL

-- Q10: Number of duplicate extra raw rows removed by the M1 deduplication.
SELECT
    'Q10',
    'Duplicate raw rows removed',
    CAST(COUNT(*) - COUNT(DISTINCT order_id) AS VARCHAR),
    'Computed from raw source order IDs; duplicate extra rows beyond first occurrence.'
FROM raw_orders

UNION ALL

-- Q11: Raw timestamps explicitly stamped UTC. Z suffixes and numeric zero
-- offsets are accepted; the source contains Z-suffixed rows and naive rows.
SELECT
    'Q11',
    'Raw rows explicitly stamped UTC',
    CAST(COUNT(*) FILTER (
        WHERE REGEXP_MATCHES(created_at, 'Z$')
           OR REGEXP_MATCHES(created_at, '.*[+-]00:?00$')
    ) AS VARCHAR),
    'Counts UTC Z suffix and explicit +00:00 / +0000 offsets; naive timestamps are not treated as UTC.'
FROM raw_orders

UNION ALL

-- Q12: Per the requested SQL definition, delivered night orders/user is
-- primary; genuine night orders/user (delivered + cancelled) is secondary.
-- Both use all assigned users, including users with zero night orders.
SELECT
    'Q12',
    'Primary: delivered night orders per assigned user - '
        || CASE WHEN experiment_group = 'control' THEN 'Control' ELSE 'Free Delivery' END,
    CAST(ROUND(delivered_orders_per_user, 6) AS VARCHAR),
    CAST(delivered_night_orders AS VARCHAR) || ' delivered night orders / '
        || CAST(assigned_users AS VARCHAR) || ' assigned users.'
FROM q12_metrics

UNION ALL

SELECT
    'Q12',
    'Primary: delivered night orders/user lift (Free Delivery vs Control)',
    CAST(ROUND(100.0 * (
        free_delivery.delivered_orders_per_user / NULLIF(control.delivered_orders_per_user, 0) - 1
    ), 4) AS VARCHAR) || '%',
    'Delivered orders are primary for this SQL Q12 answer.'
FROM q12_metrics AS control
CROSS JOIN q12_metrics AS free_delivery
WHERE control.experiment_group = 'control'
  AND free_delivery.experiment_group = 'free_delivery'

UNION ALL

SELECT
    'Q12',
    'Secondary: genuine night orders per assigned user - '
        || CASE WHEN experiment_group = 'control' THEN 'Control' ELSE 'Free Delivery' END,
    CAST(ROUND(genuine_orders_per_user, 6) AS VARCHAR),
    CAST(genuine_night_orders AS VARCHAR) || ' genuine night orders / '
        || CAST(assigned_users AS VARCHAR) || ' assigned users.'
FROM q12_metrics

UNION ALL

SELECT
    'Q12',
    'Secondary: genuine night orders/user lift (Free Delivery vs Control)',
    CAST(ROUND(100.0 * (
        free_delivery.genuine_orders_per_user / NULLIF(control.genuine_orders_per_user, 0) - 1
    ), 4) AS VARCHAR) || '%',
    'Genuine orders include delivered and cancelled night orders.'
FROM q12_metrics AS control
CROSS JOIN q12_metrics AS free_delivery
WHERE control.experiment_group = 'control'
  AND free_delivery.experiment_group = 'free_delivery'

ORDER BY question, metric;
