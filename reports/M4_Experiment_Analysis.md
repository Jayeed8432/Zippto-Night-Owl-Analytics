# M4 — Free-Delivery Experiment Analysis

> Note: duplicate copies of an order agree on time, value and status, so refund linking is not ambiguous. Q9 is night 2.72%, day 1.81%. Any “ambiguous” count below is a count of duplicated originals only.

**Validated window:** 28 September–22 November 2026 inclusive

**Night:** `[00:00, 04:00)` IST

**Assignment:** one recorded assignment date; 42,000 unique users

**Primary report metric:** delivered night orders per assigned user

**Evidence:** saved notebook results, SQL experiment report, and dashboard cohort calculations

## Executive interpretation

Free Delivery increased **delivered night orders per assigned user** from **0.650129** in Control to **0.746706**, a **+14.855%** lift. The difference is positive and statistically significant under the notebook’s Welch test. Genuine night orders (delivered + cancelled) are a corroborating secondary frequency metric: 0.676729 versus 0.779742, a +15.222% lift.

The increase in frequency did **not** translate into better economics. Net revenue per assigned user fell by ₹6.20, and contribution margin per assigned user fell by **₹19.318425** (95% CI −₹20.648717 to −₹17.988133). Conversion and mean active-customer AOV differences were not statistically significant. The evidence supports more orders per assigned user under the treatment, but does not establish a higher share of users converting to night orders.

## Assignment and randomization checks

| Group | Assigned users | Share |
|---|---:|---:|
| Control | 20,902 | 49.77% |
| Free Delivery | 21,098 | 50.23% |
| **Total** | **42,000** | **100.00%** |

All experiment rate and per-user denominators include the full assigned population, including users with zero night activity.

| Balance check | Result | Interpretation |
|---|---:|---|
| Assigned-at date count | 1 | All assignments were recorded on one date. |
| City distribution chi-square p-value | 0.492489 | No statistically significant city mix difference detected. |
| Signup-date Welch p-value | **0.008847** | Signup-date distribution differs between groups at the 5% threshold; preserve this as a limitation and consider a pre-specified covariate-adjusted sensitivity. |

City assignment counts:

| City | Control | Free Delivery |
|---|---:|---:|
| Bengaluru | 7,119 | 7,255 |
| Gurugram | 3,798 | 3,729 |
| Hyderabad | 3,731 | 3,727 |
| Mumbai | 6,254 | 6,387 |

These checks describe observed balance; they do not prove or disprove the assignment mechanism by themselves.

## Conversion and order frequency

| Metric | Control | Free Delivery | Difference (Free − Control) | Relative lift |
|---|---:|---:|---:|---:|
| Genuine night conversion (users with ≥1 genuine night order) | 21.3329% | 21.6371% | +0.3042 percentage points | +1.426% |
| **Delivered night orders per assigned user (primary)** | **0.650129** | **0.746706** | **+0.096577 orders/user** | **+14.855%** |
| Genuine night orders per assigned user (secondary) | 0.676729 | 0.779742 | +0.103013 orders/user | +15.222% |

“Genuine” counts delivered and cancelled night orders but excludes refunds and test orders. Delivered-order frequency is the requested primary Q12 measure. Both per-user metrics use all 42,000 assigned users.

### Inference

The notebook’s conversion interval is a two-proportion normal/Wald 95% interval; its chi-square p-value uses SciPy’s default continuity correction for a 2×2 table. The dashboard uses a Newcombe-Wilson score interval and disables that correction, so both interval endpoints and p-values can differ slightly by method. The SQL script uses a Wald interval with a two-sided normal-approximation p-value.

The notebook’s saved p-value is **0.454983** (SciPy’s default 2×2 continuity correction). The dashboard explicitly disables that correction and gives **p = 0.447844**; SQL’s two-sided normal approximation reports **p = 0.447830**. These small method-driven differences do not change the conclusion: conversion is not statistically significant in any of the three reports.

| Outcome | Difference | 95% CI | Test / p-value | Result |
|---|---:|---:|---|---|
| Night conversion | +0.3042 pp | −0.4814 to +1.0898 pp (Wald) | Chi-square, **p = 0.454983** | Not statistically significant |
| Delivered night orders / assigned user | +0.096577 | +0.066960 to +0.126193 | Welch, p < 0.000001 at notebook display precision | Significant positive difference |
| Genuine night orders / assigned user | +0.103013 | +0.072316 to +0.133709 | Welch, p < 0.000001 at notebook display precision | Significant positive difference |

The saved notebook rounds very small order-frequency p-values to `0.000000`; they are not literally zero. The report states **p < 0.000001**, the threshold implied by that six-decimal display.

## AOV, revenue, and contribution margin

The AOV comparison below is **mean customer-level AOV among customers with delivered night orders**, not order-weighted AOV and not an assigned-user metric. Users with no delivered night order have no AOV observation.

| Metric (per assigned user unless stated) | Control | Free Delivery | Free − Control | 95% CI for difference | Welch p-value |
|---|---:|---:|---:|---:|---:|
| Mean customer-level AOV among active buyers | ₹474.338 | ₹473.893 | −₹0.445 | −₹6.448 to +₹5.5579 | 0.884462 |
| Net revenue per assigned user | ₹82.556836 | ₹76.356933 | **−₹6.199903** | −₹9.669355 to −₹2.730450 | 0.000461 |
| Contribution margin per assigned user | −₹5.331745 | −₹24.650170 | **−₹19.318425** | −₹20.648717 to −₹17.988133 | p < 0.000001 at notebook display precision |

The contribution margin relative lift is **not reported**: the Control mean is negative, so a percentage lift is misleading. The absolute difference and its interval are the appropriate comparison.

Per-arm contribution margin is the delivered-order CM for assigned users **less their cancelled-order store-cost shares**. It uses the 42,000-person assignment denominator. Zero-order store-night overhead is excluded from arm CM and included once in full-operation reconciliation; that overhead is ₹0 in this validated window.

The associated overall night-store allocation is:

| Allocation | Amount |
|---|---:|
| Delivered night-order shares | ₹1,977,824.88 |
| Cancelled night-order shares | ₹82,975.12 |
| Zero-order overhead | ₹0.00 |
| **Full operating cost** | **₹2,060,800.00** |

These allocations reconcile to the M2 896-store-night grid. They are calculated from complete genuine delivered + cancelled night activity, not experiment filters.

### Refund sensitivity

The notebook maps refund IDs to the deduplicated original record. Under that indicative mapping, night refund GMV / delivered GMV is 2.7349% in Control and 2.7048% in Free Delivery. Refund GMV per assigned user has a Welch-test p-value of 0.063670. This is not a uniquely verified record-level attribution for ambiguous duplicate originals and is not evidence of a treatment effect at the conventional 5% threshold.

## Weekly pattern and possible novelty effect

| Week beginning (IST) | Control genuine orders/user | Free Delivery genuine orders/user | Relative lift |
|---|---:|---:|---:|
| 28 Sep 2026 | 0.083198 | 0.112949 | 35.76% |
| 05 Oct 2026 | 0.082145 | 0.104607 | 27.34% |
| 12 Oct 2026 | 0.088652 | 0.099678 | 12.44% |
| 19 Oct 2026 | 0.082576 | 0.095033 | 15.09% |
| 26 Oct 2026 | 0.083054 | 0.092141 | 10.94% |
| 02 Nov 2026 | 0.085016 | 0.095649 | 12.51% |
| 09 Nov 2026 | 0.085016 | 0.091762 | 7.94% |
| 16 Nov 2026 | 0.087073 | 0.087923 | 0.98% |

Average relative lift was **22.6566% across the first four full weeks** and **8.0901% across the last four full weeks**, a descriptive decrease of **14.5666 percentage points**. The first-week lift was 35.76%; the eighth-week lift was 0.98%. The partial week beginning 23 November is excluded.

This pattern is consistent with a possible novelty decay, but it is **not a causal or statistically tested novelty effect**. Week-level rates are descriptive, and the analysis does not establish why the treatment-control gap narrowed.

## Conclusion and limitations

Free Delivery generated more night-order frequency per assigned user, but delivered conversion was not significantly higher and treatment contribution margin was materially worse. The operational decision should weigh frequency against contribution, not treat the order lift as proof of a profitable retention effect.

- Signup-date balance differs (p = 0.008847); report it and test an appropriate pre-specified adjustment before relying on a causal interpretation.
- The experiment covers roughly eight full weeks; weekly lift decay is descriptive and long-term behavior is unknown.
- The treatment effects shown are per assigned user. AOV is calculated only among active delivered-night customers.
- Store-night cost allocation uses genuine orders; zero-order cost is zero in this period, but remains a distinct full-operation cost category.
- No percentage CM lift is shown because the Control CM mean is negative.
- The notebook’s M3 Q12 narrative calls genuine orders primary, while its result table labels delivered orders as the answer. This report follows the explicit reporting instruction: **delivered night orders/user is primary; genuine night orders/user is secondary**.
