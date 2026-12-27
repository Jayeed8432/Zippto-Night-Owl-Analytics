# M3 — 12 Business Questions

> Note: duplicate copies of an order agree on time, value and status, so refund linking is not ambiguous. Q9 is night 2.72%, day 1.81%. Any “ambiguous” count below is a count of duplicated originals only.

**Definitions:** cleaned business orders; delivered status where the question asks about orders; night `[00:00, 04:00)` IST; launch 28 September 2026. “Since launch” business metrics use the validated observation window through 22 November 2026 inclusive. Refunds are separate negative-GMV rows.

**Reproduction:** Run `sql/01_data_quality_checks.sql` and `sql/02_unit_economics.sql` in the same DuckDB connection. For Q9 and Q12, run `sql/03_business_questions.sql` as well; it creates the `q9_refund_rates` and `q12_metrics` temporary views. Each SQL block below is executable in that connection.

## Answers at a glance

| Q | Business question | Validated answer | Interpretation |
|---:|---|---|---|
| 1 | Delivered orders after cleaning, all 16 weeks | **316,981** | Cleaned delivered orders only; refund rows are not orders. |
| 2 | Net GMV by city since launch, ranked | **1 Bengaluru ₹32,123,771.74; 2 Mumbai ₹29,164,027.49; 3 Gurugram ₹17,017,372.66; 4 Hyderabad ₹16,815,852.52** | Bengaluru leads; the notebook-consistent refund mapping is indicative where raw original IDs are duplicated. |
| 3 | Night share of delivered orders since launch | **16.8904%** | 29,343 night delivered orders / 173,726 delivered orders. |
| 4 | Average order value, night vs day | **Night ₹475.08; day ₹575.30** | Night delivered orders have lower gross GMV per order. |
| 5 | On-time delivery, night vs day | **Night 80.31%; day 66.58%** | The measured on-time share is higher at night. |
| 6 | Contribution margin per order, night vs day | **Full night operating CM/order −₹21.52; day delivered-order CM/order ₹97.17** | Night figure includes cancelled store-cost shares and zero-order overhead; see the separate delivered-only night metric below. |
| 7 | Most negative night CM per delivered night order | **Hyderabad, −₹52.14** | Gurugram has the largest aggregate night loss; Hyderabad has the weakest per-order result. |
| 8 | Night repeat rate | **85.7159%** | 7,687 of 8,968 customers with a delivered night order placed at least two. |
| 9 | Refund GMV rate, night vs day | **Night 2.72%, day 1.81%** | Refunded GMV as a share of delivered GMV. |
| 10 | Duplicate raw order rows removed | **3,702** | Extra rows beyond one row per raw order ID. |
| 11 | Raw rows stamped in UTC | **102,224** | UTC `Z` suffix rows; no explicit numeric UTC offsets were observed. |
| 12 | Delivered night orders per assigned user, Free Delivery vs Control | **Control 0.650129; Free Delivery 0.746706; lift +14.855%** | Required primary metric; both denominators include all 42,000 assigned users, including zero-order users. |

Q12 supplementary genuine-order measure (delivered + cancelled): Control **0.676729**, Free Delivery **0.779742**, lift **+15.2221%**. The report follows the requested Q12 convention: **delivered** night orders per assigned user is primary; genuine night orders per assigned user is secondary.

## Q1 — Delivered orders, all 16 weeks

**Answer:** 316,981 delivered orders.

```sql
SELECT COUNT(*) AS delivered_orders
FROM business_orders
WHERE status = 'DELIVERED';
```

## Q2 — Net GMV by city since launch

**Answer:** Bengaluru ₹32,123,771.74; Mumbai ₹29,164,027.49; Gurugram ₹17,017,372.66; Hyderabad ₹16,815,852.52.

```sql
WITH city_amounts AS (
    SELECT city, gmv AS amount
    FROM observation_orders
    WHERE status = 'DELIVERED'
    UNION ALL
    SELECT original.city, refund.gmv AS amount
    FROM business_orders AS refund
    JOIN business_orders AS original
      ON original.order_id = REGEXP_REPLACE(refund.order_id, '-R$', '')
     AND original.status = 'DELIVERED'
    WHERE refund.status = 'REFUNDED'
      AND original.created_at_ist >= TIMESTAMPTZ '2026-09-28 00:00:00+05:30'
      AND original.created_at_ist <  TIMESTAMPTZ '2026-11-23 00:00:00+05:30'
)
SELECT city, ROUND(SUM(amount), 2) AS net_gmv
FROM city_amounts
GROUP BY city
ORDER BY net_gmv DESC;
```

Refunds are attributed to the matching cleaned original order for city and period; raw duplicate original IDs mean this is not a uniquely verified raw-record mapping.

## Q3 — Share of delivered orders that are night orders

**Answer:** 16.8904%.

```sql
SELECT
    100.0 * COUNT(*) FILTER (WHERE is_night) / COUNT(*) AS night_order_share_pct
FROM delivered_order_economics;
```

## Q4 — Night and day average order value

**Answer:** night ₹475.08; day ₹575.30.

```sql
SELECT
    CASE WHEN is_night THEN 'Night 00-04' ELSE 'Day 04-23' END AS time_band,
    ROUND(AVG(gmv), 2) AS aov,
    COUNT(*) AS delivered_orders
FROM delivered_order_economics
GROUP BY is_night
ORDER BY is_night DESC;
```

AOV is delivered GMV divided by delivered orders; it is not net revenue.

## Q5 — On-time delivery percentage

**Answer:** night 80.31%; day 66.58%.

```sql
SELECT
    CASE WHEN is_night THEN 'Night 00-04' ELSE 'Day 04-23' END AS time_band,
    100.0 * COUNT(*) FILTER (
        WHERE delivered_minutes <= promised_minutes
    ) / COUNT(*) AS on_time_pct
FROM delivered_order_economics
WHERE delivered_minutes IS NOT NULL
  AND promised_minutes IS NOT NULL
GROUP BY is_night
ORDER BY is_night DESC;
```

Only delivered orders with both duration fields are in the denominator.

## Q6 — Contribution margin per order

**Answer:** full operating night CM per delivered night order −₹21.52; day delivered-order CM per order ₹97.17. Delivered-only night order CM before cancelled-order shares and zero-order overhead is **−₹18.69**.

```sql
SELECT
    full_night_operating_cm_per_delivered_order
        AS full_night_operating_cm_per_delivered_order,
    day_delivered_cm_per_order,
    delivered_night_order_cm / NULLIF(delivered_night_orders, 0)
        AS night_delivered_order_cm_before_cancelled_shares
FROM m2_operating_summary;
```

The full operating night metric includes delivered-order CM, cancelled-order store-cost shares, and zero-order store-night overhead. The delivered-only metric excludes those extra operating allocations. There were zero zero-order store-nights in this validated period.

## Q7 — City with the most negative night CM per delivered night order

**Answer:** Hyderabad, −₹52.14 per delivered night order.

```sql
SELECT city, full_night_operating_cm_per_delivered_order
FROM night_city_operating_profitability
WHERE delivered_night_orders > 0
ORDER BY full_night_operating_cm_per_delivered_order
LIMIT 1;
```

## Q8 — Night repeat rate

**Answer:** 85.7159%; 7,687 repeat customers among 8,968 customers with at least one delivered night order.

```sql
WITH customer_night_orders AS (
    SELECT customer_id, COUNT(*) AS night_orders
    FROM delivered_order_economics
    WHERE is_night
    GROUP BY customer_id
)
SELECT
    100.0 * COUNT(*) FILTER (WHERE night_orders >= 2) / COUNT(*) AS repeat_rate_pct,
    COUNT(*) FILTER (WHERE night_orders >= 2) AS repeat_customers,
    COUNT(*) AS night_customers
FROM customer_night_orders;
```

## Q9 — Night and day refund GMV rates

**Answer:** night 2.72%, day 1.81%. The SQL below also prints an exclusion sensitivity; it is not the answer, because duplicate copies of an original order agree on time, value and status.

```sql
SELECT
    CASE WHEN is_night THEN 'Night' ELSE 'Day' END AS time_band,
    ROUND(
        100.0 * refund_gmv_including_ambiguous / delivered_gmv, 4
    ) AS refund_rate_including_ambiguous_pct,
    ROUND(
        100.0 * refund_gmv_excluding_ambiguous / delivered_gmv, 4
    ) AS refund_rate_excluding_ambiguous_pct,
    ambiguous_base_ids
FROM q9_refund_rates
ORDER BY is_night DESC;
```

Refund GMV is the absolute value of linked negative refund GMV; delivered GMV is the denominator.

## Q10 — Duplicate raw order rows removed

**Answer:** 3,702 extra rows.

```sql
SELECT COUNT(*) - COUNT(DISTINCT order_id) AS duplicate_extra_rows
FROM raw_orders;
```

## Q11 — Raw rows stamped in UTC

**Answer:** 102,224 rows with a trailing `Z`. There are zero explicit numeric UTC-offset rows in the source.

```sql
SELECT COUNT(*) AS raw_utc_rows
FROM raw_orders
WHERE REGEXP_MATCHES(created_at, 'Z$')
   OR REGEXP_MATCHES(created_at, '.*[+-]00:?00$');
```

## Q12 — Delivered night orders per assigned user (primary)

**Answer:** Control 0.650129; Free Delivery 0.746706; lift +14.855% (about +14.85%).

```sql
SELECT
    experiment_group,
    delivered_night_orders,
    assigned_users,
    delivered_orders_per_user
FROM q12_metrics
ORDER BY experiment_group;

SELECT
    100.0 * (
        free.delivered_orders_per_user / control.delivered_orders_per_user - 1
    ) AS delivered_night_orders_per_user_lift_pct
FROM q12_metrics AS control
CROSS JOIN q12_metrics AS free
WHERE control.experiment_group = 'control'
  AND free.experiment_group = 'free_delivery';
```

Every assigned user is in the denominator: Control 20,902 and Free Delivery 21,098, total 42,000. Supplementary genuine night orders per assigned user are 0.676729 and 0.779742, respectively, a +15.2221% lift.

## Cross-check notes

- SQL reproduces the notebook’s post-launch city net GMV values, order counts, AOVs, on-time rates, CM figures, night repeat rate, duplicate count, and UTC `Z` count.
- SQL reports Q9 inclusion and exclusion rates; the dashboard’s reported inclusion rate is consistent with the notebook. The exclusion result is a separate sensitivity, not a replacement of the original rate.
- **Notebook wording discrepancy:** its Q12 summary table labels delivered orders per assigned user as the Q12 answer, while its Business Interpretations call genuine orders primary and delivered orders secondary. This report follows the explicit requested Q12 primary metric (delivered) and reports genuine as secondary; the notebook was not modified.
- City night results are contribution margins, not fully loaded city profit.
