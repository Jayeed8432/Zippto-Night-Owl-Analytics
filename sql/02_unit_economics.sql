-- Run after 01_data_quality_checks.sql in the same DuckDB connection.
-- The observation period is the validated M2/M4 window: 2026-09-28 through
-- 2026-11-22 inclusive. Night is IST [00:00, 04:00).

CREATE OR REPLACE VIEW observation_orders AS
SELECT
    business_orders.*,
    timezone('Asia/Kolkata', business_orders.created_at_ist) AS local_order_ts,
    CAST(timezone('Asia/Kolkata', business_orders.created_at_ist) AS DATE) AS order_date,
    CAST(EXTRACT(HOUR FROM timezone('Asia/Kolkata', business_orders.created_at_ist)) AS INTEGER)
        AS order_hour,
    (
        EXTRACT(HOUR FROM timezone('Asia/Kolkata', business_orders.created_at_ist)) * 3600
        + EXTRACT(MINUTE FROM timezone('Asia/Kolkata', business_orders.created_at_ist)) * 60
        + EXTRACT(SECOND FROM timezone('Asia/Kolkata', business_orders.created_at_ist))
    ) AS seconds_after_midnight,
    (
        EXTRACT(HOUR FROM timezone('Asia/Kolkata', business_orders.created_at_ist)) * 3600
        + EXTRACT(MINUTE FROM timezone('Asia/Kolkata', business_orders.created_at_ist)) * 60
        + EXTRACT(SECOND FROM timezone('Asia/Kolkata', business_orders.created_at_ist))
    ) < 14400 AS is_night,
    COALESCE(stores.night_enabled, FALSE) AS night_enabled
FROM business_orders
LEFT JOIN stores USING (store_id)
WHERE business_orders.created_at_ist >= TIMESTAMPTZ '2026-09-28 00:00:00+05:30'
  AND business_orders.created_at_ist < TIMESTAMPTZ '2026-11-23 00:00:00+05:30';

-- Count genuine night activity by enabled store-night. Cancelled orders are
-- included in this allocation denominator but are never counted as delivered.
CREATE OR REPLACE VIEW genuine_night_store_counts AS
SELECT
    store_id,
    order_date,
    COUNT(*) AS genuine_night_orders,
    COUNT(*) FILTER (WHERE status = 'DELIVERED') AS delivered_night_orders,
    COUNT(*) FILTER (WHERE status = 'CANCELLED') AS cancelled_night_orders
FROM observation_orders
WHERE status IN ('DELIVERED', 'CANCELLED')
  AND is_night
  AND night_enabled
GROUP BY store_id, order_date;

-- Generate every eligible store-night, including dates with no genuine orders.
CREATE OR REPLACE VIEW store_night_grid AS
SELECT
    enabled.store_id,
    enabled.city AS store_city,
    CAST(calendar.night_date AS DATE) AS order_date,
    COALESCE(activity.genuine_night_orders, 0) AS genuine_night_orders,
    config.night_store_cost_per_store_per_night_inr AS store_night_cost,
    CASE
        WHEN COALESCE(activity.genuine_night_orders, 0) = 0
        THEN config.night_store_cost_per_store_per_night_inr
        ELSE 0
    END AS zero_order_store_night_cost
FROM stores AS enabled
CROSS JOIN generate_series(
    DATE '2026-09-28',
    DATE '2026-11-22',
    INTERVAL 1 DAY
) AS calendar(night_date)
LEFT JOIN genuine_night_store_counts AS activity
    ON activity.store_id = enabled.store_id
   AND activity.order_date = CAST(calendar.night_date AS DATE)
CROSS JOIN cost_config AS config
WHERE enabled.night_enabled;

-- Delivered order CM follows M2: net revenue less rider, packaging, and the
-- delivered order's share of its genuine (delivered + cancelled) store-night.
CREATE OR REPLACE VIEW delivered_order_economics AS
SELECT
    order_data.order_id,
    order_data.customer_id,
    order_data.store_id,
    order_data.city,
    order_data.order_date,
    order_data.order_hour,
    order_data.status,
    order_data.is_night,
    order_data.night_enabled,
    order_data.gmv,
    order_data.discount,
    order_data.delivery_fee,
    order_data.promised_minutes,
    order_data.delivered_minutes,
    activity.genuine_night_orders,
    (config.gross_margin_on_goods * (order_data.gmv - order_data.discount)
        + order_data.delivery_fee) AS net_revenue,
    rider.rider_cost_per_order,
    config.packaging_cost_per_order AS packaging_cost,
    CASE
        WHEN order_data.is_night AND order_data.night_enabled
        THEN config.night_store_cost_per_store_per_night_inr
             / NULLIF(activity.genuine_night_orders, 0)
        ELSE 0
    END AS allocated_night_store_cost,
    (config.gross_margin_on_goods * (order_data.gmv - order_data.discount)
        + order_data.delivery_fee)
        - rider.rider_cost_per_order
        - config.packaging_cost_per_order
        - CASE
            WHEN order_data.is_night AND order_data.night_enabled
            THEN config.night_store_cost_per_store_per_night_inr
                 / NULLIF(activity.genuine_night_orders, 0)
            ELSE 0
          END AS contribution_margin
FROM observation_orders AS order_data
LEFT JOIN genuine_night_store_counts AS activity
    ON activity.store_id = order_data.store_id
   AND activity.order_date = order_data.order_date
LEFT JOIN rider_cost_by_hour AS rider
    ON rider.hour = order_data.order_hour
CROSS JOIN cost_config AS config
WHERE order_data.status = 'DELIVERED';

-- Cancelled orders contribute their store-night cost share to full operating
-- night CM. M2 does not charge cancelled orders rider or packaging costs.
CREATE OR REPLACE VIEW cancelled_store_night_cost_shares AS
SELECT
    order_data.order_id,
    order_data.customer_id,
    order_data.store_id,
    order_data.city,
    order_data.order_date,
    config.night_store_cost_per_store_per_night_inr
        / NULLIF(activity.genuine_night_orders, 0) AS cancelled_store_night_cost_share
FROM observation_orders AS order_data
INNER JOIN genuine_night_store_counts AS activity
    ON activity.store_id = order_data.store_id
   AND activity.order_date = order_data.order_date
CROSS JOIN cost_config AS config
WHERE order_data.status = 'CANCELLED'
  AND order_data.is_night
  AND order_data.night_enabled;

-- M2-style full-period summary. The full store-night grid charges zero-order
-- overhead exactly once and is independent of any later query filters.
CREATE OR REPLACE VIEW m2_operating_summary AS
WITH
delivered_summary AS (
    SELECT
        COUNT(*) AS delivered_orders,
        SUM(gmv) AS delivered_gmv,
        SUM(net_revenue) AS delivered_net_revenue,
        SUM(rider_cost_per_order) AS delivered_rider_cost,
        SUM(packaging_cost) AS delivered_packaging_cost,
        SUM(allocated_night_store_cost) AS delivered_allocated_night_cost,
        SUM(contribution_margin) AS delivered_order_cm,
        COUNT(*) FILTER (WHERE is_night) AS delivered_night_orders,
        SUM(contribution_margin) FILTER (WHERE is_night) AS delivered_night_order_cm,
        SUM(contribution_margin) FILTER (WHERE NOT is_night) AS delivered_day_order_cm,
        SUM(allocated_night_store_cost) FILTER (WHERE is_night)
            AS delivered_night_store_cost
    FROM delivered_order_economics
),
cancelled_summary AS (
    SELECT SUM(cancelled_store_night_cost_share) AS cancelled_night_store_cost
    FROM cancelled_store_night_cost_shares
),
store_night_summary AS (
    SELECT
        COUNT(*) AS eligible_store_nights,
        SUM(store_night_cost) AS full_store_night_cost,
        COUNT(*) FILTER (WHERE genuine_night_orders = 0) AS zero_order_store_nights,
        SUM(zero_order_store_night_cost) AS zero_order_store_night_cost
    FROM store_night_grid
)
SELECT
    delivered_summary.*,
    cancelled_summary.cancelled_night_store_cost,
    store_night_summary.eligible_store_nights,
    store_night_summary.full_store_night_cost,
    store_night_summary.zero_order_store_nights,
    store_night_summary.zero_order_store_night_cost,
    delivered_summary.delivered_night_order_cm
        - cancelled_summary.cancelled_night_store_cost
        - store_night_summary.zero_order_store_night_cost AS full_night_operating_cm,
    (
        delivered_summary.delivered_night_order_cm
        - cancelled_summary.cancelled_night_store_cost
        - store_night_summary.zero_order_store_night_cost
    ) / NULLIF(delivered_summary.delivered_night_orders, 0)
        AS full_night_operating_cm_per_delivered_order,
    delivered_summary.delivered_day_order_cm
        / NULLIF(
            delivered_summary.delivered_orders - delivered_summary.delivered_night_orders,
            0
        ) AS day_delivered_cm_per_order,
    (
        delivered_summary.delivered_night_store_cost
        + cancelled_summary.cancelled_night_store_cost
        + store_night_summary.zero_order_store_night_cost
    ) AS allocated_and_unallocated_night_store_cost
FROM delivered_summary
CROSS JOIN cancelled_summary
CROSS JOIN store_night_summary;

-- City night profitability attributes cancelled shares by order city and empty
-- store-night overhead by the store's own city. The source data has aligned
-- order and store cities; the calculations remain explicit about attribution.
CREATE OR REPLACE VIEW night_city_operating_profitability AS
WITH
delivered_city AS (
    SELECT
        city,
        COUNT(*) AS delivered_night_orders,
        SUM(contribution_margin) AS delivered_night_order_cm
    FROM delivered_order_economics
    WHERE is_night
    GROUP BY city
),
cancelled_city AS (
    SELECT city, SUM(cancelled_store_night_cost_share) AS cancelled_cost_share
    FROM cancelled_store_night_cost_shares
    GROUP BY city
),
zero_cost_city AS (
    SELECT store_city AS city, SUM(zero_order_store_night_cost) AS zero_order_cost
    FROM store_night_grid
    WHERE genuine_night_orders = 0
    GROUP BY store_city
),
city_list AS (
    SELECT city FROM delivered_city
    UNION
    SELECT city FROM cancelled_city
    UNION
    SELECT city FROM zero_cost_city
)
SELECT
    city_list.city,
    COALESCE(delivered_city.delivered_night_orders, 0) AS delivered_night_orders,
    COALESCE(delivered_city.delivered_night_order_cm, 0) AS delivered_night_order_cm,
    COALESCE(cancelled_city.cancelled_cost_share, 0) AS cancelled_cost_share,
    COALESCE(zero_cost_city.zero_order_cost, 0) AS zero_order_cost,
    COALESCE(delivered_city.delivered_night_order_cm, 0)
        - COALESCE(cancelled_city.cancelled_cost_share, 0)
        - COALESCE(zero_cost_city.zero_order_cost, 0) AS full_night_operating_cm,
    (
        COALESCE(delivered_city.delivered_night_order_cm, 0)
        - COALESCE(cancelled_city.cancelled_cost_share, 0)
        - COALESCE(zero_cost_city.zero_order_cost, 0)
    ) / NULLIF(COALESCE(delivered_city.delivered_night_orders, 0), 0)
        AS full_night_operating_cm_per_delivered_order
FROM city_list
LEFT JOIN delivered_city USING (city)
LEFT JOIN cancelled_city USING (city)
LEFT JOIN zero_cost_city USING (city);

-- Unit-economics result table: M2 totals, night/day order CM, full night
-- operating CM, store-night reconciliation, and city profitability.
WITH
all_city_economics AS (
    SELECT
        city,
        COUNT(*) AS delivered_orders,
        SUM(contribution_margin) AS delivered_order_cm
    FROM delivered_order_economics
    GROUP BY city
),
time_band_economics AS (
    SELECT
        CASE WHEN is_night THEN 'Night 00-04' ELSE 'Day 04-23' END AS time_band,
        COUNT(*) AS delivered_orders,
        SUM(contribution_margin) AS delivered_order_cm
    FROM delivered_order_economics
    GROUP BY is_night
),
report AS (
    SELECT 'M2 reconciliation' AS section, 'All validated stores' AS segment,
           'Eligible delivered orders' AS metric,
           CAST(delivered_orders AS VARCHAR) AS value,
           'Delivered status only, 2026-09-28 through 2026-11-22 IST' AS note
    FROM m2_operating_summary
    UNION ALL
    SELECT 'M2 reconciliation', 'All validated stores', 'Delivered GMV',
           CAST(ROUND(delivered_gmv, 2) AS VARCHAR), 'Gross delivered GMV'
    FROM m2_operating_summary
    UNION ALL
    SELECT 'M2 reconciliation', 'All validated stores', 'Net revenue',
           CAST(ROUND(delivered_net_revenue, 2) AS VARCHAR),
           '22% of (GMV - discount) + recorded delivery fee'
    FROM m2_operating_summary
    UNION ALL
    SELECT 'M2 reconciliation', 'All validated stores', 'Rider cost',
           CAST(ROUND(delivered_rider_cost, 2) AS VARCHAR),
           'Hourly rate from cost_rider_by_hour.csv'
    FROM m2_operating_summary
    UNION ALL
    SELECT 'M2 reconciliation', 'All validated stores', 'Packaging cost',
           CAST(ROUND(delivered_packaging_cost, 2) AS VARCHAR),
           'Per delivered order from cost_sheet.json'
    FROM m2_operating_summary
    UNION ALL
    SELECT 'Store-night reconciliation', 'All night-enabled stores',
           'Eligible store-nights', CAST(eligible_store_nights AS VARCHAR),
           'Generated from enabled stores x dates in the validated window'
    FROM m2_operating_summary
    UNION ALL
    SELECT 'Store-night reconciliation', 'All night-enabled stores',
           'Full store-night cost', CAST(ROUND(full_store_night_cost, 2) AS VARCHAR),
           'Every eligible store-night is charged once'
    FROM m2_operating_summary
    UNION ALL
    SELECT 'Store-night reconciliation', 'All night-enabled stores',
           'Delivered allocation', CAST(ROUND(delivered_night_store_cost, 2) AS VARCHAR),
           'Only delivered orders receive delivered-order allocated store cost'
    FROM m2_operating_summary
    UNION ALL
    SELECT 'Store-night reconciliation', 'All night-enabled stores',
           'Cancelled-order cost share',
           CAST(ROUND(cancelled_night_store_cost, 2) AS VARCHAR),
           'Cancelled orders share the genuine delivered + cancelled denominator'
    FROM m2_operating_summary
    UNION ALL
    SELECT 'Store-night reconciliation', 'All night-enabled stores',
           'Zero-order store-night cost',
           CAST(ROUND(zero_order_store_night_cost, 2) AS VARCHAR),
           CAST(zero_order_store_nights AS VARCHAR) || ' zero-order store-nights'
    FROM m2_operating_summary
    UNION ALL
    SELECT 'Store-night reconciliation', 'All night-enabled stores',
           'Allocation difference',
           CAST(ROUND(
               allocated_and_unallocated_night_store_cost - full_store_night_cost, 2
           ) AS VARCHAR),
           'Delivered allocation + cancelled share + zero-order cost - full cost'
    FROM m2_operating_summary
    UNION ALL
    SELECT 'Night operating economics', 'Night 00-04',
           'Full operating contribution margin',
           CAST(ROUND(full_night_operating_cm, 2) AS VARCHAR),
           'Includes delivered CM, cancelled shares, and zero-order overhead'
    FROM m2_operating_summary
    UNION ALL
    SELECT 'Night operating economics', 'Night 00-04',
           'Full operating CM per delivered night order',
           CAST(ROUND(full_night_operating_cm_per_delivered_order, 2) AS VARCHAR),
           'Full night operating CM divided by delivered night orders'
    FROM m2_operating_summary
    UNION ALL
    SELECT 'Delivered-order unit economics', time_band,
           'Delivered-order CM per delivered order',
           CAST(ROUND(delivered_order_cm / NULLIF(delivered_orders, 0), 2) AS VARCHAR),
           'Does not include cancelled shares or zero-order overhead'
    FROM time_band_economics
    UNION ALL
    SELECT 'City delivered-order economics', city,
           'Delivered-order CM per delivered order',
           CAST(ROUND(delivered_order_cm / NULLIF(delivered_orders, 0), 2) AS VARCHAR),
           CAST(delivered_orders AS VARCHAR) || ' delivered orders'
    FROM all_city_economics
    UNION ALL
    SELECT 'City night operating profitability', city,
           'Full night operating CM per delivered night order',
           CAST(ROUND(full_night_operating_cm_per_delivered_order, 2) AS VARCHAR),
           CAST(delivered_night_orders AS VARCHAR) || ' delivered night orders; '
             || 'includes cancelled and zero-order store-night costs'
    FROM night_city_operating_profitability
)
SELECT section, segment, metric, value, note
FROM report
ORDER BY section, segment, metric;
