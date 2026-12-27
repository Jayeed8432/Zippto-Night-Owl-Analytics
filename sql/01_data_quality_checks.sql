-- Run this file first from the repository root in a DuckDB connection.
-- All paths are relative to the repository root. Source CSVs are read as text
-- first so that mixed timestamp formats and dirty source values remain visible.

CREATE OR REPLACE VIEW raw_orders AS
SELECT *
FROM read_csv_auto('dataset/raw/orders.csv', header = true, all_varchar = true);

CREATE OR REPLACE VIEW cleaned_orders_source AS
SELECT *
FROM read_csv_auto('data/cleaned_orders.csv', header = true, all_varchar = true);

-- Typed view of the existing M1-cleaned order file. No raw-data cleaning is
-- performed here; malformed values remain NULL for the checks below to report.
CREATE OR REPLACE VIEW cleaned_orders AS
SELECT
    order_id,
    customer_id,
    store_id,
    rider_id,
    city,
    created_at,
    source_system,
    status,
    TRY_CAST(gmv AS DOUBLE) AS gmv,
    TRY_CAST(discount AS DOUBLE) AS discount,
    TRY_CAST(delivery_fee AS DOUBLE) AS delivery_fee,
    promo_code,
    TRY_CAST(promised_minutes AS DOUBLE) AS promised_minutes,
    TRY_CAST(delivered_minutes AS DOUBLE) AS delivered_minutes,
    TRY_CAST(is_test AS BOOLEAN) AS is_test,
    TRY_CAST(created_at_ist AS TIMESTAMPTZ) AS created_at_ist,
    TRY_CAST(order_hour AS INTEGER) AS order_hour,
    TRY_CAST(seconds_after_midnight AS INTEGER) AS seconds_after_midnight,
    TRY_CAST(night_exact AS BOOLEAN) AS night_exact,
    TRY_CAST(week_start AS TIMESTAMPTZ) AS week_start
FROM cleaned_orders_source;

-- This business view relies on the cleaned dataset's test-order flag. The
-- corresponding checks below should show no test orders in the M1-cleaned file.
CREATE OR REPLACE VIEW business_orders AS
SELECT *
FROM cleaned_orders
WHERE is_test IS FALSE;

CREATE OR REPLACE VIEW customers AS
SELECT
    customer_id,
    city,
    TRY_CAST(signup_date AS DATE) AS signup_date
FROM read_csv_auto('dataset/raw/customers.csv', header = true, all_varchar = true);

CREATE OR REPLACE VIEW stores AS
SELECT
    store_id,
    city,
    TRY_CAST(night_enabled AS BOOLEAN) AS night_enabled
FROM read_csv_auto('dataset/raw/stores.csv', header = true, all_varchar = true);

CREATE OR REPLACE VIEW riders AS
SELECT rider_id, city
FROM read_csv_auto('dataset/raw/riders.csv', header = true, all_varchar = true);

CREATE OR REPLACE VIEW rider_cost_by_hour AS
SELECT
    TRY_CAST(hour AS INTEGER) AS hour,
    TRY_CAST(rider_cost_per_order AS DOUBLE) AS rider_cost_per_order
FROM read_csv_auto('dataset/raw/cost_rider_by_hour.csv', header = true, all_varchar = true);

CREATE OR REPLACE VIEW experiment_assignments AS
SELECT
    customer_id,
    experiment_group,
    TRY_CAST(assigned_at AS DATE) AS assigned_at
FROM read_csv_auto('dataset/raw/experiment_assignment.csv', header = true, all_varchar = true);

CREATE OR REPLACE VIEW cost_config AS
SELECT *
FROM read_json_auto('dataset/raw/cost_sheet.json');

-- Raw/clean duplicate, NULL, city, timestamp, and assignment checks.
-- The result is one report table so it is easy to execute from the DuckDB CLI
-- or Python API and capture all checks from this file.
WITH
raw_duplicate_summary AS (
    SELECT
        COUNT(*) AS raw_rows,
        COUNT(DISTINCT order_id) AS distinct_order_ids,
        COUNT(*) - COUNT(DISTINCT order_id) AS duplicate_extra_rows,
        COUNT(*) FILTER (WHERE order_id IS NULL OR TRIM(order_id) = '') AS null_order_ids
    FROM raw_orders
),
cleaned_duplicate_summary AS (
    SELECT
        COUNT(*) AS cleaned_rows,
        COUNT(DISTINCT order_id) AS distinct_order_ids,
        COUNT(*) - COUNT(DISTINCT order_id) AS duplicate_extra_rows,
        COUNT(*) FILTER (WHERE is_test IS TRUE) AS remaining_test_orders,
        COUNT(*) FILTER (WHERE is_test IS NULL) AS invalid_test_flags,
        COUNT(*) FILTER (WHERE created_at_ist IS NULL) AS invalid_ist_timestamps
    FROM cleaned_orders
),
raw_original_duplicate_ids AS (
    SELECT order_id AS base_order_id
    FROM raw_orders
    WHERE status <> 'REFUNDED'
      AND order_id IS NOT NULL
    GROUP BY order_id
    HAVING COUNT(*) > 1
),
raw_refund_bases AS (
    SELECT DISTINCT REGEXP_REPLACE(order_id, '-R$', '') AS base_order_id
    FROM raw_orders
    WHERE status = 'REFUNDED'
      AND order_id IS NOT NULL
),
ambiguous_refund_bases AS (
    SELECT refund.base_order_id
    FROM raw_refund_bases AS refund
    INNER JOIN raw_original_duplicate_ids AS duplicate
        ON refund.base_order_id = duplicate.base_order_id
),
post_launch_ambiguous_refund_bases AS (
    SELECT DISTINCT ambiguous.base_order_id
    FROM ambiguous_refund_bases AS ambiguous
    INNER JOIN business_orders AS original
        ON original.order_id = ambiguous.base_order_id
    WHERE original.status = 'DELIVERED'
      AND original.created_at_ist >= TIMESTAMPTZ '2026-09-28 00:00:00+05:30'
      AND original.created_at_ist < TIMESTAMPTZ '2026-11-23 00:00:00+05:30'
),
null_checks AS (
    SELECT 'raw_orders' AS source, 'order_id' AS column_name,
           COUNT(*) FILTER (WHERE order_id IS NULL OR TRIM(order_id) = '') AS null_rows
    FROM raw_orders
    UNION ALL
    SELECT 'raw_orders', 'customer_id',
           COUNT(*) FILTER (WHERE customer_id IS NULL OR TRIM(customer_id) = '')
    FROM raw_orders
    UNION ALL
    SELECT 'raw_orders', 'store_id',
           COUNT(*) FILTER (WHERE store_id IS NULL OR TRIM(store_id) = '')
    FROM raw_orders
    UNION ALL
    SELECT 'raw_orders', 'city',
           COUNT(*) FILTER (WHERE city IS NULL OR TRIM(city) = '')
    FROM raw_orders
    UNION ALL
    SELECT 'raw_orders', 'created_at',
           COUNT(*) FILTER (WHERE created_at IS NULL OR TRIM(created_at) = '')
    FROM raw_orders
    UNION ALL
    SELECT 'raw_orders', 'status',
           COUNT(*) FILTER (WHERE status IS NULL OR TRIM(status) = '')
    FROM raw_orders
    UNION ALL
    SELECT 'raw_orders', 'gmv',
           COUNT(*) FILTER (WHERE TRY_CAST(gmv AS DOUBLE) IS NULL)
    FROM raw_orders
    UNION ALL
    SELECT 'raw_orders', 'discount',
           COUNT(*) FILTER (WHERE TRY_CAST(discount AS DOUBLE) IS NULL)
    FROM raw_orders
    UNION ALL
    SELECT 'raw_orders', 'delivery_fee',
           COUNT(*) FILTER (WHERE TRY_CAST(delivery_fee AS DOUBLE) IS NULL)
    FROM raw_orders
    UNION ALL
    SELECT 'cleaned_orders', 'order_id',
           COUNT(*) FILTER (WHERE order_id IS NULL OR TRIM(order_id) = '')
    FROM cleaned_orders_source
    UNION ALL
    SELECT 'cleaned_orders', 'customer_id',
           COUNT(*) FILTER (WHERE customer_id IS NULL OR TRIM(customer_id) = '')
    FROM cleaned_orders_source
    UNION ALL
    SELECT 'cleaned_orders', 'store_id',
           COUNT(*) FILTER (WHERE store_id IS NULL OR TRIM(store_id) = '')
    FROM cleaned_orders_source
    UNION ALL
    SELECT 'cleaned_orders', 'city',
           COUNT(*) FILTER (WHERE city IS NULL OR TRIM(city) = '')
    FROM cleaned_orders_source
    UNION ALL
    SELECT 'cleaned_orders', 'created_at_ist',
           COUNT(*) FILTER (WHERE created_at_ist IS NULL OR TRIM(created_at_ist) = '')
    FROM cleaned_orders_source
    UNION ALL
    SELECT 'cleaned_orders', 'gmv',
           COUNT(*) FILTER (WHERE gmv IS NULL OR TRY_CAST(gmv AS DOUBLE) IS NULL)
    FROM cleaned_orders_source
    UNION ALL
    SELECT 'cleaned_orders', 'discount',
           COUNT(*) FILTER (WHERE discount IS NULL OR TRY_CAST(discount AS DOUBLE) IS NULL)
    FROM cleaned_orders_source
    UNION ALL
    SELECT 'cleaned_orders', 'delivery_fee',
           COUNT(*) FILTER (
               WHERE delivery_fee IS NULL OR TRY_CAST(delivery_fee AS DOUBLE) IS NULL
           )
    FROM cleaned_orders_source
),
timestamp_summary AS (
    SELECT
        COUNT(*) FILTER (WHERE REGEXP_MATCHES(created_at, 'Z$')) AS utc_z_rows,
        COUNT(*) FILTER (
            WHERE REGEXP_MATCHES(created_at, '.*[+-]00:?00$')
        ) AS utc_zero_offset_rows,
        COUNT(*) FILTER (
            WHERE REGEXP_MATCHES(created_at, 'Z$')
               OR REGEXP_MATCHES(created_at, '.*[+-][0-9]{2}:?[0-9]{2}$')
        ) AS explicitly_zoned_rows,
        COUNT(*) FILTER (
            WHERE NOT REGEXP_MATCHES(
                created_at, '(Z$|.*[+-][0-9]{2}:?[0-9]{2}$)'
            )
        ) AS timezone_naive_rows
    FROM raw_orders
),
city_summary AS (
    SELECT
        (SELECT COUNT(DISTINCT city) FROM raw_orders) AS raw_city_spellings,
        (SELECT COUNT(DISTINCT city) FROM cleaned_orders) AS cleaned_city_names,
        (SELECT STRING_AGG(DISTINCT city, ', ' ORDER BY city) FROM raw_orders) AS raw_city_list,
        (SELECT STRING_AGG(DISTINCT city, ', ' ORDER BY city) FROM cleaned_orders) AS cleaned_city_list
),
assignment_summary AS (
    SELECT
        COUNT(*) AS assignment_rows,
        COUNT(DISTINCT customer_id) AS assigned_customers,
        COUNT(*) - COUNT(DISTINCT customer_id) AS duplicate_assignment_rows
    FROM experiment_assignments
),
rider_hour_summary AS (
    SELECT COUNT(DISTINCT hour) AS distinct_cost_hours,
           COUNT(*) FILTER (WHERE rider_cost_per_order IS NULL) AS missing_cost_rows
    FROM rider_cost_by_hour
),
checks AS (
    SELECT 'Raw order duplicates' AS check_name, 'raw_rows' AS metric,
           CAST(raw_rows AS VARCHAR) AS observed_value,
           'Raw source rows before M1 deduplication' AS detail
    FROM raw_duplicate_summary
    UNION ALL
    SELECT 'Raw order duplicates', 'distinct_order_ids',
           CAST(distinct_order_ids AS VARCHAR), 'Distinct raw order IDs'
    FROM raw_duplicate_summary
    UNION ALL
    SELECT 'Raw order duplicates', 'duplicate_extra_rows',
           CAST(duplicate_extra_rows AS VARCHAR),
           'Rows beyond the first occurrence of each raw order ID'
    FROM raw_duplicate_summary
    UNION ALL
    SELECT 'Raw order NULLs', 'missing_order_ids',
           CAST(null_order_ids AS VARCHAR), 'Missing or blank IDs'
    FROM raw_duplicate_summary
    UNION ALL
    SELECT 'Cleaned order integrity', 'cleaned_rows',
           CAST(cleaned_rows AS VARCHAR), 'Rows in data/cleaned_orders.csv'
    FROM cleaned_duplicate_summary
    UNION ALL
    SELECT 'Cleaned order integrity', 'duplicate_extra_rows',
           CAST(duplicate_extra_rows AS VARCHAR), 'Expected to be zero after M1'
    FROM cleaned_duplicate_summary
    UNION ALL
    SELECT 'Cleaned order integrity', 'remaining_test_orders',
           CAST(remaining_test_orders AS VARCHAR), 'Expected to be zero after M1'
    FROM cleaned_duplicate_summary
    UNION ALL
    SELECT 'Cleaned order integrity', 'invalid_ist_timestamps',
           CAST(invalid_ist_timestamps AS VARCHAR), 'Unparseable created_at_ist values'
    FROM cleaned_duplicate_summary
    UNION ALL
    SELECT 'NULL checks', source || '.' || column_name,
           CAST(null_rows AS VARCHAR), 'NULL or blank / invalid values'
    FROM null_checks
    UNION ALL
    SELECT 'City checks', 'raw_distinct_city_spellings',
           CAST(raw_city_spellings AS VARCHAR), raw_city_list
    FROM city_summary
    UNION ALL
    SELECT 'City checks', 'cleaned_distinct_city_names',
           CAST(cleaned_city_names AS VARCHAR), cleaned_city_list
    FROM city_summary
    UNION ALL
    SELECT 'Timestamp checks', 'raw_Z_suffix_rows',
           CAST(utc_z_rows AS VARCHAR), 'Explicit UTC timestamps ending in Z'
    FROM timestamp_summary
    UNION ALL
    SELECT 'Timestamp checks', 'raw_UTC_zero_offset_rows',
           CAST(utc_zero_offset_rows AS VARCHAR), 'Explicit +00:00 / +0000 UTC offsets'
    FROM timestamp_summary
    UNION ALL
    SELECT 'Timestamp checks', 'raw_explicitly_zoned_rows',
           CAST(explicitly_zoned_rows AS VARCHAR), 'Any Z or numeric-offset timestamp'
    FROM timestamp_summary
    UNION ALL
    SELECT 'Timestamp checks', 'raw_timezone_naive_rows',
           CAST(timezone_naive_rows AS VARCHAR), 'No timezone suffix in created_at'
    FROM timestamp_summary
    UNION ALL
    SELECT 'Refund-link checks', 'ambiguous_refund_base_ids_full_data',
           CAST(COUNT(*) AS VARCHAR),
           'Refund base IDs whose original order ID is duplicated in raw non-refund rows'
    FROM ambiguous_refund_bases
    UNION ALL
    SELECT 'Refund-link checks', 'ambiguous_refund_base_ids_post_launch',
           CAST(COUNT(*) AS VARCHAR),
           'Ambiguous bases linked to delivered originals in the validated period'
    FROM post_launch_ambiguous_refund_bases
    UNION ALL
    SELECT 'Experiment assignment', 'assignment_rows',
           CAST(assignment_rows AS VARCHAR), 'Rows in the original assignment file'
    FROM assignment_summary
    UNION ALL
    SELECT 'Experiment assignment', 'unique_assigned_customers',
           CAST(assigned_customers AS VARCHAR), 'Unique customer assignments'
    FROM assignment_summary
    UNION ALL
    SELECT 'Experiment assignment', 'duplicate_assignment_rows',
           CAST(duplicate_assignment_rows AS VARCHAR), 'Expected to be zero'
    FROM assignment_summary
    UNION ALL
    SELECT 'Rider cost coverage', 'distinct_hour_values',
           CAST(distinct_cost_hours AS VARCHAR), 'Should cover the order-hour range'
    FROM rider_hour_summary
    UNION ALL
    SELECT 'Rider cost coverage', 'missing_cost_rows',
           CAST(missing_cost_rows AS VARCHAR), 'Missing rider cost values'
    FROM rider_hour_summary
)
SELECT check_name, metric, observed_value, detail
FROM checks
ORDER BY check_name, metric;
