# M1 — Data Quality Report

> Note: duplicate copies of an order agree on time, value and status, so refund linking is not ambiguous. Q9 is night 2.72%, day 1.81%. Any “ambiguous” count below is a count of duplicated originals only.

**Project:** Zippto Night Owl — Food Delivery Analytics

**Primary evidence:** `notebooks/01_data_exploration.ipynb`, the cleaned CSV, raw CSVs, and `sql/01_data_quality_checks.sql`

**Audit scope:** `dataset/raw/orders.csv` → deduplicated orders → test-excluded business orders

**Status:** Reconciled to the saved M1 notebook results

## Executive summary

The raw order file contains **340,249 rows** and **336,547 unique order IDs**. M1 removed 3,702 extra rows associated with duplicate IDs, standardized 13 raw city spellings to four canonical cities, converted mixed timestamps to IST, and removed 900 unique test orders. The resulting `data/cleaned_orders.csv` contains **335,647 rows**, including delivered, cancelled, and refund records.

The data is usable for the validated analysis with two material qualifications: 2,569 duplicate order-ID groups contain conflicting field values, and 107 refund base IDs link to duplicated original-order IDs. The notebook retains the first record for each duplicate ID; that does not resolve the underlying source conflict or prove a unique refund-to-original attribution.

## Row-count reconciliation

| Stage / measure | Rows or IDs | Reconciliation |
|---|---:|---|
| Raw source rows | 340,249 | Original file retained unchanged |
| Unique raw order IDs | 336,547 | Raw rows less 3,702 duplicate extra rows |
| Duplicate extra rows removed | 3,702 | 1,133 exact-duplicate IDs; 2,569 conflicting-duplicate IDs |
| Deduplicated records | 336,547 | `drop_duplicates(order_id, keep="first")` in M1 |
| Test rows flagged in raw file | 917 | Some flags occur on rows later removed as duplicates |
| Unique test orders removed after deduplication | 900 | Deduplicated rows flagged as test |
| Final cleaned business rows | 335,647 | 336,547 less 900; includes refund rows |

The final cleaned status counts reconcile exactly:

| Status | Cleaned rows |
|---|---:|
| Delivered | 316,981 |
| Cancelled | 8,661 |
| Refunded | 10,005 |
| **Total** | **335,647** |

Refund rows are not new orders and must not be included in delivered-order counts.

## Findings and cleaning decisions

### Duplicate order IDs

Of 3,702 duplicate-ID groups, M1 classified 1,133 as exact duplicates and 2,569 as conflicting duplicate groups. Conflicts occurred in `city` (1,794 groups), `created_at` (1,547), and `source_system` (1,547); the notebook reports 1,547 IDs with source-system conflicts requiring unresolved handling. The duplicate rule retains the first row for each `order_id`. Because no trusted source-priority rule resolves these conflicts, the retained row is a reproducible cleaning choice, not proof that the conflicting raw record was false.

### Refund rows and attribution

| Refund audit | Count |
|---|---:|
| Raw refund rows | 10,128 |
| Unique refund IDs after order-ID deduplication | 10,005 |
| Duplicate refund-ID groups / extra rows removed | 123 |
| Exact duplicate refund IDs | 42 |
| Conflicting duplicate refund IDs | 81 |
| Refund base IDs with no matching raw original ID | 0 |
| Negative-GMV rows not labelled `REFUNDED` | 0 |

Matching a `-R` suffix-stripped refund ID to an original ID establishes that a matching ID exists; it does **not** establish a unique raw original record when that original ID is duplicated. The raw-data audit identifies **107 ambiguous refund base IDs overall**, including **58 post-launch** IDs. No arbitrary record-level mapping is asserted. M3 reports the notebook-consistent deduplicated mapping as indicative and includes a sensitivity calculation excluding the 58 post-launch ambiguous bases.

### City normalization

The raw order file contains **13 distinct city spellings**. M1 strips whitespace, lowercases for matching, maps known variants (for example, `BLR`/`Bangalore` to Bengaluru and `Bombay` to Mumbai), and retains a copy of the raw city field. The cleaned business data has **four canonical cities**—Bengaluru, Gurugram, Hyderabad, and Mumbai—with **zero unmapped/missing cities**.

### Timestamp normalization

The raw `created_at` column has **102,224 `Z`-suffixed UTC timestamps** and **238,025 timezone-naive timestamps**; no numeric UTC offsets were found. M1 treats explicit `Z` timestamps as UTC and converts them to `Asia/Kolkata`. Naive timestamps are interpreted as IST wall time and localized to IST before conversion. After duplicate removal, the notebook reports 101,137 explicitly tagged rows and 235,410 naive rows. It reports **zero unparsed timestamps**.

This is an explicit interpretation of the source format, not a way to infer timezone information that is absent from naive timestamps. M2–M4 use the validated `created_at_ist` column.

### Test orders and all-history delivered GMV reconciliation

The notebook reconciles the ₹870 test-order difference after de-duplication. The raw source CSV also includes duplicate order rows, so its direct delivered-GMV sum is a separate stage:

| Stage | Delivered orders | Delivered GMV |
|---|---:|---:|
| Raw source CSV, before duplicate removal | 321,328 | ₹181,599,936.46 |
| Deduplicated, before test exclusion | 317,851 | ₹179,632,076.20 |
| Cleaned business delivered orders | 316,981 | ₹179,631,206.20 |
| Test delivered orders excluded | 870 | ₹870.00 |

The raw-source-to-deduplicated delivered-GMV difference is ₹1,967,860.26 and reflects duplicate rows plus the notebook’s first-row conflict handling. After de-duplication, the remaining ₹870 difference is fully reconciled to the 870 delivered test orders removed. The notebook labels its deduplicated, pre-test sum “Raw delivered revenue”; this report names that stage explicitly to distinguish it from the literal raw CSV sum. Both are sums of `gmv`, not M2 net revenue.

## Cross-checks and limitations

- SQL and notebook agree on 340,249 raw rows, 3,702 duplicate extra rows, 335,647 cleaned rows, 900 unique test orders removed, and the 107/58 refund ambiguity counts.
- Required identifiers, city values, financial values, and cleaned IST timestamps pass the SQL NULL/parse checks; the cleaned dataset has no duplicate order IDs or remaining test rows.
- Source-system conflicts and the 81 conflicting duplicate refund IDs remain unresolved at raw-record level. Keeping the first row does not create authoritative provenance.
- Refund base IDs are matched by ID, but the 107/58 ambiguities prevent unique raw-original attribution. Refund-rate results using the deduplicated mapping are indicative.
- Raw datasets were preserved; cleaning was performed into a separate business dataset.

## Interpretation

The M1 output is fit for the defined business questions when analysis uses the cleaned dataset, delivered status where required, IST timestamps, and explicit test/refund handling. Metrics involving ambiguous original-order refund attribution should be read with the documented sensitivity range rather than as uniquely verified refund linkage.
