# M7 — AI Usage and Judgment

> Note: duplicate copies of an order agree on time, value and status, so refund linking is not ambiguous. Q9 is night 2.72%, day 1.81%. Any “ambiguous” count below is a count of duplicated originals only.

## Purpose and scope

AI was used as an analytical and writing assistant while preparing the Zippto
Night Owl project. It was not treated as the source of business facts. The
original competition brief defines the questions; the validated notebook is
the primary numerical reference; cleaned/raw data and executable SQL provide
reproducible cross-checks.

## Actual AI use

AI assistance was used to:

- inspect project schemas, notebook calculations, SQL outputs, and dashboard
  logic;
- draft and validate DuckDB queries for data quality, unit economics,
  business questions, and experiment reporting;
- organize the report narrative and presentation tables/charts; and
- produce report and CFO-memo layouts from verified project values.

AI did not create synthetic orders, assign customers to experiment groups,
change source data, or replace the validated notebook calculations. The
analysis retains the project’s IST night definition, validated observation
window, 896-store-night scope, ₹2,060,800 cost, and requested Q12 primary
metric.

## Human oversight and verification

The project owner supplied the competition definitions and explicitly
confirmed the validated date window, store-night scope/cost, and the required
Q12 primary metric. Those instructions govern this report where older
narrative wording differs.

The figures in this deliverable were checked against saved notebook outputs,
the cleaned/raw project files, executed SQL, and the dashboard’s experiment
calculation definitions. Reproducible checks include:

- the 340,249 → 336,547 → 335,647 M1 row-count sequence;
- the 896 store-nights and ₹2,060,800 full store-night cost;
- M2 allocation and CM reconciliation;
- the 42,000 assigned-user denominators and experiment arm rates; and
- the 107/58 ambiguous refund-base counts and Q9 sensitivity.

These are cross-system consistency checks, not an independent external audit.
The project owner or a second analyst should review this report before
external publication, especially the experiment interpretation and refund
limitations.

## Genuine AI error identified and corrected

During SQL data-quality validation, an AI-generated timestamp audit regex
counted **zero explicitly timezone-stamped rows**, despite the raw file
containing **102,224 timestamps ending in `Z`**. The initial pattern only
recognized numeric UTC offsets and omitted the `Z` suffix. The raw timestamp
distribution and notebook were checked, the query was corrected to count
`Z` suffixes as well as numeric offsets, and the script was rerun. The
corrected output reports 102,224 explicitly zoned rows, 238,025 naive rows,
and zero numeric-offset rows.

This is why generated queries were run against the actual files rather than
accepted from inspection alone.

## Judgment calls and limitations

- **Q12 terminology:** the saved notebook table reports delivered night
  orders per assigned user as the answer, while its interpretation text calls
  genuine night orders primary. This report follows the explicit instruction
  to make delivered night orders/user primary and presents genuine
  orders/user as secondary.
- **Refund attribution:** AI did not invent unique original-order links for
  duplicate IDs. The deduplicated mapping is labelled indicative, and the
  58-base exclusion is shown as a sensitivity.
- **Profit language:** the available data supports contribution margin, not
  fully loaded company profit. The reports use CM terminology even where the
  dashboard uses the shorthand “profit” in some chart labels.
- **Statistical inference:** M4 intervals and tests retain the notebook’s
  methods and rounding. Very small Welch p-values printed as `0.000000` are
  reported as below the notebook’s six-decimal display threshold, not as
  exactly zero.

## Responsible use statement

The analyst remains accountable for the definitions, analysis, interpretation,
and recommendations. AI-generated text and code are drafts until verified
against project evidence. No unsupported business data or unverified causal
claims should be presented as fact.
