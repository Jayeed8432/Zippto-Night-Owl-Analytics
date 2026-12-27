# Zippto Night Owl SQL analytics

This folder contains DuckDB SQL for the existing M1-cleaned order dataset and
the raw project inputs. The scripts do not modify source data or the notebook.
Run them in numerical order in the same DuckDB connection: later scripts use
views created by earlier scripts.

## Files

1. `01_data_quality_checks.sql` — checks raw/cleaned row counts, duplicate
   rows, NULLs, city spellings, IST timestamp validity, UTC suffixes,
   experiment assignments, rider-cost coverage, and refund-link ambiguity.
2. `02_unit_economics.sql` — defines the validated launch window and night
   store-night grid, calculates delivered and cancelled cost allocations,
   reconciles M2 store-night costs, and reports city night operating CM.
3. `03_business_questions.sql` — answers all 12 questions in
   `dataset/raw/questions.md`, including the Q9 refund-rate sensitivity and
   both Q12 order-per-assigned-user measures.
4. `04_experiment_analysis.sql` — reports Control and Free Delivery outcomes,
   assigned-user rates, contribution margin, conversion inference, cost
   allocation, and automated reconciliation checks.

## Run with Python

Install DuckDB (validated with DuckDB 2.0.1):

```powershell
python -m pip install "duckdb>=2.0,<3.0"
```

From the repository root, start Python and run:

```python
import duckdb
from pathlib import Path

connection = duckdb.connect(":memory:")
for sql_path in (
    "sql/01_data_quality_checks.sql",
    "sql/02_unit_economics.sql",
    "sql/03_business_questions.sql",
    "sql/04_experiment_analysis.sql",
):
    print(f"\n--- {sql_path} ---")
    result = connection.execute(
        Path(sql_path).read_text(encoding="utf-8")
    ).df()
    print(result.to_string(index=False))
```

The paths in each SQL file are relative to the repository root. An in-memory
connection is sufficient; the input files remain unchanged. The final
statement in each file returns that script's report.

## Validated scope and reference outputs

- Business analysis window: 28 September through 22 November 2026 inclusive,
  using cleaned IST timestamps.
- Night: `[00:00, 04:00)` IST; other hours are day.
- Night-enabled store scope: 16 stores x 56 nights = 896 store-nights.
- Full store-night cost: ₹2,060,800, charged once per eligible store-night.
- M2 reference: 173,726 delivered orders; delivered GMV ₹97,003,805.44; net
  revenue ₹23,403,846.33; rider cost ₹6,728,164; packaging ₹1,216,082.
- Store-night allocation: ₹1,977,824.88 to delivered night orders and
  ₹82,975.12 to cancelled night-order shares; zero-order overhead is ₹0 in
  this period. The full night operating CM is −₹631,513.43, or −₹21.52 per
  delivered night order.
- Q12 primary as requested for this SQL answer: delivered night orders per
  assigned user are 0.650129 Control and 0.746706 Free Delivery (14.855% lift).
  Genuine night orders per assigned user are the secondary measure: 0.676729
  and 0.779742 (15.2221% lift). Both use all 42,000 assigned users.
- Q9 rate including ambiguous links is indicative and uses the existing
  deduplicated cleaned original-order mapping: night 2.7188%, day 1.8104%.
  Excluding the 58 ambiguous post-launch refund base IDs gives night 2.6923%
  and day 1.7869%.

The SQL calculates these outputs from the project files; the figures above
are reference points for checking the executed reports, not query inputs.

## Logic notes and limitations

- **Refund mapping:** refund rows are separate negative-GMV rows whose IDs end
  in `-R`. Q2 and the Q9 inclusion measure link a refund to the matching
  cleaned original-order ID, consistent with the notebook's deduplicated
  mapping. The raw dataset has 107 refund base IDs whose original IDs occur
  multiple times; 58 are in the post-launch period. Those links cannot be
  uniquely attributed to raw original records. Q9 also excludes the ambiguous
  bases as a sensitivity check; neither query invents a raw-record mapping.
- **Timezones:** raw `created_at` contains 102,224 `Z`-suffixed timestamps and
  238,025 timezone-naive timestamps; no numeric UTC offsets were observed.
  Queries use the existing `created_at_ist` values in the cleaned dataset,
  rather than assuming naive raw timestamps are UTC.
- **Q6 margin distinction:** night delivered-order CM/order is a delivered
  unit metric. Full night operating CM/order additionally reflects cancelled
  store-cost shares and zero-order store-night overhead. The day measure is
  delivered-order CM/order. These are contribution-margin measures, not
  complete business profit; the available cost model does not establish all
  company-level costs.
- **Experiment cost:** the store-night allocation denominator always uses
  genuine night orders (delivered plus cancelled) from the complete validated
  population, not a filtered or delivered-only population. Experiment-arm CM
  per assigned user includes delivered-order CM less cancelled store-cost
  shares. Zero-order overhead is excluded from arm CM and included once in
  full-operation CM. Any unassigned activity is shown separately for cost
  reconciliation.
- **Inference:** Script 04 reports a two-proportion Wald 95% confidence
  interval and a two-sided normal-approximation p-value for genuine night
  conversion. This is not the notebook's chi-square test; use the notebook
  result when reproducing its exact inferential method.

## Comparison with the notebook

The core SQL definitions match M1–M4: delivered-only order metrics, the
validated 28 September–22 November period, IST `[00:00, 04:00)` night band,
M2 cost inputs, genuine-order store-night allocation, and full 896
store-night cost scope. The executed SQL reproduces the M2 amounts above and
the M3 city net GMV values: Bengaluru ₹32,123,771.74; Mumbai ₹29,164,027.49;
Gurugram ₹17,017,372.66; Hyderabad ₹16,815,852.52.

There is a wording inconsistency in the notebook's M3 Q12: its result table
labels delivered orders per assigned user as the Q12 answer, while the
Business Interpretations describe genuine night orders per assigned user as
primary. This SQL follows the explicit SQL request: delivered night
orders/user is primary and genuine night orders/user is secondary, while
reporting both. The SQL experiment report also labels its conversion
confidence interval and approximate p-value separately from the notebook's
chi-square test. Refund rates using the deduplicated map are likewise
indicative, with the 58-base exclusion shown as a sensitivity analysis.
