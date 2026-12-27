# M2 — Unit Economics Report

**Period:** 28 September–22 November 2026 inclusive, using cleaned IST timestamps

**Night:** 00:00 inclusive to 04:00 exclusive IST

**Primary source:** validated M2 calculations in `notebooks/01_data_exploration.ipynb`, cross-checked with `sql/02_unit_economics.sql` and the Streamlit dashboard logic

## Executive readout

The validated post-launch population contains **173,726 delivered orders** and **₹97,003,805.44 delivered GMV**. After applying the 22% gross margin on discounted goods and adding recorded delivery fees, net revenue is **₹23,403,846.33**. After rider, packaging, and full store-night costs, total contribution margin is **₹13,398,800.33**.

The aggregate hides a material time-band difference: day contribution margin is **₹14,030,313.76**, while full night operating contribution margin is **−₹631,513.43** (a **₹6.32 lakh** loss). This report calls the latter *operating contribution margin*, not company-wide profit; several business costs are not in the supplied cost model.

## Definitions and calculation

| Term | M2 definition |
|---|---|
| GMV | Sum of delivered-order `gmv`; test orders and non-delivered statuses are excluded |
| Discount | Order discount; applied before the gross-margin rate, not deducted a second time |
| Goods gross margin | `22% × (GMV − discount)` using `cost_sheet.json` |
| Net revenue | Goods gross margin + recorded delivery fee |
| Rider cost | Order-hour rider rate from `cost_rider_by_hour.csv` |
| Packaging cost | ₹7 per delivered order |
| Night store cost | ₹2,300 per night-enabled store-night; 16 stores × 56 nights = 896 store-nights |
| Contribution margin | Net revenue − rider cost − packaging − applicable store-night cost |

Refund rows are separate negative-GMV records. They are not delivered orders and are not included in M2 delivered revenue or contribution margin. Refunds are analyzed separately in M3.

## Financial reconciliation

| M2 measure | Validated amount |
|---|---:|
| Delivered orders | 173,726 |
| Delivered GMV | ₹97,003,805.44 |
| Delivered discounts | ₹2,011,185.76 |
| Recorded delivery fees | ₹2,505,470.00 |
| Gross margin on discounted goods (22%) | ₹20,898,376.33 |
| Net revenue | ₹23,403,846.33 |
| Rider cost | ₹6,728,164.00 |
| Packaging cost | ₹1,216,082.00 |
| Full store-night cost | ₹2,060,800.00 |
| **Aggregate contribution margin** | **₹13,398,800.33** |

The arithmetic reconciles: ₹23,403,846.33 − ₹6,728,164 − ₹1,216,082 − ₹2,060,800 = ₹13,398,800.33.

## Night cost allocation and time-band results

The store-night cost denominator is **genuine night activity**—delivered plus cancelled orders—by store and night. A delivered order receives its share of its store-night cost in delivered-order CM. Cancelled orders receive only their proportional store-cost share; M2 does not assign rider or packaging cost to cancelled orders. Any store-night without genuine activity would remain overhead, charged once. In the validated period, there were no zero-order store-nights.

| Night cost reconciliation | Amount |
|---|---:|
| Delivered-order store-cost allocation | ₹1,977,824.88 |
| Cancelled-order store-cost share | ₹82,975.12 |
| Zero-order store-night overhead | ₹0.00 |
| **Total / 896 store-nights** | **₹2,060,800.00** |

| Time band | Delivered-order CM before cancelled shares | Full operating CM | Metric used for comparison |
|---|---:|---:|---|
| Night 00:00–04:00 | −₹548,538.31 | **−₹631,513.43** | −₹21.52 per delivered night order |
| Day `[04:00, 24:00)` | ₹14,030,313.76 | ₹14,030,313.76 | ₹97.17 per delivered day order |

The two night unit figures are not interchangeable. **−₹18.69** is delivered-order CM per night order before subtracting cancelled-order shares and zero-order overhead. **−₹21.52** is full night operating CM per delivered night order after those operating allocations. The M2 total is the authoritative operating result.

## City economics

| City | Delivered-order CM/order, all hours | Delivered night orders | Full night operating CM by city | Full night operating CM per delivered night order |
|---|---:|---:|---:|---:|
| Bengaluru | ₹80.43 | 10,070 | −₹17,815.72 | −₹1.77 |
| Gurugram | ₹73.26 | 5,239 | −₹265,379.95 | −₹50.65 |
| Hyderabad | ₹73.10 | 5,061 | −₹263,896.17 | **−₹52.14** |
| Mumbai | ₹79.60 | 8,973 | −₹84,421.58 | −₹9.41 |

All four cities have negative night operating CM. **Hyderabad is the weakest on a per-delivered-night-order basis**, while **Gurugram has the largest aggregate night loss**. These answer different questions and should not be conflated. All-hours delivered-order CM remains positive in each city.

The displayed city night amounts sum to −₹631,513.42, one paise above the displayed full-period total of −₹631,513.43. City allocations are calculated from unrounded store-night shares and rounded only for display; the full-period total is summed and rounded independently. This **₹0.01 difference is rounding**, not an unreconciled operating-cost item.

## Break-even sensitivity

The night operation needs **₹631,513.43 of additional contribution margin over this 56-night period** to reach zero, holding the M2 scope fixed. That is ₹11,277.03 per night across the whole network, or approximately **₹21.52 per delivered night order** if the full shortfall were spread evenly over the current 29,343 delivered night orders.

As a simple volume illustration only, the delivered night orders generated about **₹48.71 of CM per order before store-night allocation**. If every incremental order were delivered and that unit contribution stayed unchanged, ₹2,300 / ₹48.71 implies roughly **47.2 delivered orders per store-night** to cover the store-night cost. The observed average is **32.75 delivered night orders per eligible store-night** (29,343 / 896). This is not a forecast or a complete break-even model: actual store-cost allocation uses delivered and cancelled genuine orders, and order mix, discounts, rider cost, delivery fees, and cancellation rates can change with volume.

## Limitations

- The cost sheet covers the modeled gross margin, delivery fees, rider cost, packaging, and night store cost. It does not establish fully loaded company profit or include unprovided corporate, marketing, technology, or support costs.
- Night-store costs are fixed at ₹2,300 per eligible store-night and the validated period is capped at 22 November. Delayed 23 November refund rows do not extend the store-night grid.
- The unit break-even sensitivity is static. It describes the gap under current assumptions, not the causal effect of a proposed price or volume change.
- City aggregate and per-order rankings differ because city order volumes differ.
