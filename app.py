import json
from pathlib import Path

import numpy as np
import pandas as pd
import plotly.express as px
import plotly.graph_objects as go
import streamlit as st
from scipy import stats


BASE_DIR = Path(__file__).resolve().parent
DATA_DIR = BASE_DIR / "data"
CLEANED_ORDERS_PATH = DATA_DIR / "cleaned_orders.csv"
if not CLEANED_ORDERS_PATH.is_file():
    # A compressed copy is small enough to commit to GitHub
    CLEANED_ORDERS_PATH = DATA_DIR / "cleaned_orders.csv.gz"
RAW_DIR = BASE_DIR / "dataset" / "raw"

LAUNCH_DATE = pd.Timestamp("2026-09-28", tz="Asia/Kolkata")
OBSERVATION_END = pd.Timestamp("2026-11-22", tz="Asia/Kolkata")
NIGHT_STORE_COST = 2300.0
NIGHT_ENABLED_STORE_COUNT = 16
VALIDATED_STORE_NIGHTS = 56 * NIGHT_ENABLED_STORE_COUNT
IST = "Asia/Kolkata"


def parse_ist_timestamps(values):
    """Parse aware timestamps as instants and naive timestamps as IST wall time."""
    values = values.astype("string").str.strip()
    has_timezone = values.str.contains(
        r"(?:Z|[+-]\d{2}:?\d{2})$", regex=True, na=False
    )
    parsed = pd.Series(
        pd.NaT, index=values.index, dtype=f"datetime64[ns, {IST}]"
    )
    if has_timezone.any():
        parsed.loc[has_timezone] = pd.to_datetime(
            values.loc[has_timezone], format="mixed", utc=True, errors="coerce"
        ).dt.tz_convert(IST)
    if (~has_timezone).any():
        naive = pd.to_datetime(
            values.loc[~has_timezone], format="mixed", errors="coerce"
        )
        parsed.loc[~has_timezone] = naive.dt.tz_localize(
            IST, ambiguous="NaT", nonexistent="NaT"
        )
    return parsed


def within_observation_period(dataframe):
    return dataframe["created_at_ist"].ge(LAUNCH_DATE) & dataframe[
        "created_at_ist"
    ].lt(OBSERVATION_END + pd.Timedelta(days=1))

st.set_page_config(
    page_title="Zippto Night Owl Analytics",
    page_icon=":moon:",
    layout="wide",
)


def load_data():
    if not CLEANED_ORDERS_PATH.is_file():
        st.error(
            "The validated cleaned dataset is required at "
            f"`{CLEANED_ORDERS_PATH}`. Restore or generate it with the approved "
            "M1 cleaning workflow. Raw `orders.csv` will not be substituted; "
            "the dashboard has stopped."
        )
        st.stop()

    wanted = {
        "order_id", "customer_id", "store_id", "city", "status", "gmv",
        "discount", "delivery_fee", "promised_minutes", "delivered_minutes",
        "is_test", "created_at_ist",
    }
    # Read only the columns the dashboard uses, to save memory
    orders = pd.read_csv(CLEANED_ORDERS_PATH, usecols=lambda c: c in wanted)
    required_order_columns = {
        "order_id",
        "customer_id",
        "store_id",
        "city",
        "status",
        "gmv",
        "discount",
        "delivery_fee",
        "promised_minutes",
        "delivered_minutes",
        "is_test",
        "created_at_ist",
    }
    missing_order_columns = required_order_columns.difference(orders.columns)
    if missing_order_columns:
        st.error(
            "The cleaned orders dataset is missing required M1-validated columns: "
            + ", ".join(sorted(missing_order_columns))
            + ". The dashboard has stopped rather than rebuilding or substituting "
            "an unvalidated dataset."
        )
        st.stop()
    if orders["order_id"].isna().any() or orders["order_id"].duplicated().any():
        st.error(
            "The cleaned orders dataset contains missing or duplicate order IDs. "
            "Restore the M1-validated dataset; the dashboard will not deduplicate it."
        )
        st.stop()
    test_flags = orders["is_test"].astype("string").str.lower()
    if orders["is_test"].isna().any() or not test_flags.isin(["false", "0"]).all():
        st.error(
            "The cleaned orders dataset must already exclude test orders under the "
            "M1 cleaning rules. The dashboard will not clean or filter them."
        )
        st.stop()

    for column in ["gmv", "discount", "delivery_fee"]:
        numeric_values = pd.to_numeric(orders[column], errors="coerce")
        if orders[column].isna().any() or numeric_values.isna().any():
            st.error(
                f"The M1-cleaned dataset has missing or non-numeric values in "
                f"`{column}`. Restore the validated dataset; missing financial "
                "values will not be replaced with zero."
            )
            st.stop()
        orders[column] = numeric_values

    timestamp_column = (
        "created_at_ist" if "created_at_ist" in orders.columns else "created_at"
    )
    orders["created_at_ist"] = parse_ist_timestamps(orders[timestamp_column])
    if orders["created_at_ist"].isna().any():
        st.error(
            f"{orders['created_at_ist'].isna().sum():,} timestamps in the M1-cleaned "
            "dataset could not be parsed as IST. The dashboard has stopped."
        )
        st.stop()

    orders["seconds_after_midnight"] = (
        orders["created_at_ist"].dt.hour * 3600
        + orders["created_at_ist"].dt.minute * 60
        + orders["created_at_ist"].dt.second
    )
    orders["night_exact"] = orders["seconds_after_midnight"] < 4 * 3600
    orders["hour_band"] = orders["night_exact"].map(
        {True: "Night 00-04", False: "Day 04-23"}
    )
    orders["order_hour"] = orders["created_at_ist"].dt.hour
    orders["order_date"] = orders["created_at_ist"].dt.normalize()
    orders["week_start"] = (
        orders["order_date"]
        - pd.to_timedelta(orders["created_at_ist"].dt.day_of_week, unit="D")
    )
    orders["week_label"] = orders["week_start"].dt.strftime("%Y-%m-%d")

    experiment = pd.read_csv(RAW_DIR / "experiment_assignment.csv")
    if experiment["customer_id"].duplicated().any():
        raise ValueError("Experiment assignments contain duplicate customer IDs.")
    if set(experiment["experiment_group"].dropna().unique()) != {
        "control", "free_delivery"
    }:
        raise ValueError("Unexpected experiment group labels in assignment data.")
    customers = pd.read_csv(RAW_DIR / "customers.csv")
    stores = pd.read_csv(RAW_DIR / "stores.csv")
    rider_cost = pd.read_csv(RAW_DIR / "cost_rider_by_hour.csv")
    with open(RAW_DIR / "cost_sheet.json", "r", encoding="utf-8") as file:
        cost_sheet = json.load(file)

    orders = orders.drop(columns=["experiment_group"], errors="ignore").merge(
        experiment, on="customer_id", how="left", validate="many_to_one"
    ).merge(
        stores[["store_id", "night_enabled"]], on="store_id", how="left",
        validate="many_to_one"
    ).merge(
        customers[["customer_id", "city", "signup_date"]],
        on="customer_id",
        how="left",
        suffixes=("", "_customer"),
        validate="many_to_one",
    )
    orders["night_enabled"] = orders["night_enabled"].fillna(False).astype(bool)
    return orders, experiment, customers, stores, rider_cost, cost_sheet


def safe_sum(dataframe, column):
    if dataframe.empty or column not in dataframe:
        return 0.0
    return float(pd.to_numeric(dataframe[column], errors="coerce").fillna(0).sum())


def format_inr(value):
    return f"₹{value:,.0f}"


def format_pct(value):
    return f"{value:.2f}%"


def apply_unit_economics(dataframe, rider_cost, cost_sheet, genuine_counts=None):
    result = dataframe.copy()
    if "date" not in result and "order_date" in result:
        result["date"] = result["order_date"]
    result["net_revenue"] = (
        cost_sheet["gross_margin_on_goods"]
        * (result["gmv"] - result["discount"])
        + result["delivery_fee"]
    )
    result = result.merge(
        rider_cost, left_on="order_hour", right_on="hour", how="left", validate="many_to_one"
    )
    result["packaging_cost"] = cost_sheet["packaging_cost_per_order"]

    if genuine_counts is None:
        raise ValueError("Pass full-period genuine counts for store-night allocation.")
    result = result.merge(
        genuine_counts, on=["store_id", "order_date"], how="left"
    )
    result["allocated_night_store_cost"] = 0.0
    night_mask = (
        result["night_exact"]
        & result["night_enabled"].fillna(False)
        & result["status"].eq("DELIVERED")
        & result["genuine_night_orders"].gt(0)
    )
    result.loc[night_mask, "allocated_night_store_cost"] = (
        cost_sheet["night_store_cost_per_store_per_night_inr"]
        / result.loc[night_mask, "genuine_night_orders"]
    )
    result["contribution_margin"] = (
        result["net_revenue"]
        - result["rider_cost_per_order"].fillna(0)
        - result["packaging_cost"]
        - result["allocated_night_store_cost"]
    )
    return result


@st.cache_data
def compute_experiment_metrics(orders, experiment, rider_cost, cost_sheet, genuine_counts):
    assignment = experiment[["customer_id", "experiment_group"]].copy()
    if assignment["customer_id"].duplicated().any():
        raise ValueError("Experiment results require one assignment per customer.")
    if assignment["customer_id"].nunique() != 42_000:
        raise AssertionError("Experiment analysis must include all 42,000 assigned users.")

    night = orders[
        (orders["status"].isin(["DELIVERED", "CANCELLED"]))
        & (orders["night_exact"])
        & orders["night_enabled"].fillna(False)
    ].copy()
    delivered_night = orders[
        (orders["status"] == "DELIVERED")
        & (orders["night_exact"])
        & orders["night_enabled"].fillna(False)
    ].copy()

    genuine_exp = night.drop(columns=["experiment_group"], errors="ignore").merge(
        assignment, on="customer_id", how="inner", validate="many_to_one"
    )
    delivered_exp = delivered_night.drop(columns=["experiment_group"], errors="ignore").merge(
        assignment, on="customer_id", how="inner", validate="many_to_one"
    )

    genuine_user = genuine_exp.groupby(
        ["customer_id", "experiment_group"]
    ).size().rename("genuine_orders").reset_index()
    delivered_user = delivered_exp.groupby(
        ["customer_id", "experiment_group"]
    ).size().rename("delivered_orders").reset_index()

    user_metrics = assignment.merge(
        genuine_user, on=["customer_id", "experiment_group"], how="left"
    ).merge(
        delivered_user, on=["customer_id", "experiment_group"], how="left"
    )
    user_metrics["genuine_orders"] = user_metrics["genuine_orders"].fillna(0)
    user_metrics["delivered_orders"] = user_metrics["delivered_orders"].fillna(0)
    delivered_exp = apply_unit_economics(
        delivered_exp, rider_cost, cost_sheet, genuine_counts=genuine_counts
    )
    net_by_user = delivered_exp.groupby(
        ["customer_id", "experiment_group"]
    )["net_revenue"].sum().rename("net_revenue").reset_index()
    cm_by_user = delivered_exp.groupby(
        ["customer_id", "experiment_group"]
    )["contribution_margin"].sum().rename("contribution_margin").reset_index()
    gmv_by_user = delivered_exp.groupby(
        ["customer_id", "experiment_group"]
    )["gmv"].sum().rename("gmv").reset_index()
    cancelled_exp = genuine_exp[genuine_exp["status"].eq("CANCELLED")].merge(
        genuine_counts, on=["store_id", "order_date"], how="left"
    )
    cancelled_exp["cancelled_store_cost_share"] = (
        cost_sheet["night_store_cost_per_store_per_night_inr"]
        / cancelled_exp["genuine_night_orders"]
    )
    cancelled_cost_by_user = cancelled_exp.groupby(
        ["customer_id", "experiment_group"]
    )["cancelled_store_cost_share"].sum().rename(
        "cancelled_store_cost_share"
    ).reset_index()

    user_metrics = user_metrics.merge(
        net_by_user, on=["customer_id", "experiment_group"], how="left"
    ).merge(
        cm_by_user, on=["customer_id", "experiment_group"], how="left"
    ).merge(
        gmv_by_user, on=["customer_id", "experiment_group"], how="left"
    ).merge(
        cancelled_cost_by_user, on=["customer_id", "experiment_group"], how="left"
    )
    user_metrics[
        ["net_revenue", "contribution_margin", "gmv", "cancelled_store_cost_share"]
    ] = user_metrics[
        ["net_revenue", "contribution_margin", "gmv", "cancelled_store_cost_share"]
    ].fillna(0)
    user_metrics["contribution_margin"] -= user_metrics["cancelled_store_cost_share"]

    if len(user_metrics) != assignment["customer_id"].nunique():
        raise AssertionError("Experiment user metrics do not cover all assigned users.")
    if user_metrics["customer_id"].duplicated().any():
        raise AssertionError("Experiment user metrics contain duplicate customers.")

    summary = user_metrics.groupby("experiment_group").agg(
        assigned_users=("customer_id", "nunique"),
        converters=("genuine_orders", lambda values: (values > 0).sum()),
        genuine_orders=("genuine_orders", "sum"),
        delivered_orders=("delivered_orders", "sum"),
        net_revenue=("net_revenue", "sum"),
        contribution_margin=("contribution_margin", "sum"),
        gmv=("gmv", "sum"),
        cancelled_store_cost_share=("cancelled_store_cost_share", "sum"),
    ).reset_index()
    summary["conversion_rate"] = summary["converters"] / summary["assigned_users"]
    summary["genuine_per_user"] = summary["genuine_orders"] / summary["assigned_users"]
    summary["delivered_per_user"] = summary["delivered_orders"] / summary["assigned_users"]
    summary["net_per_user"] = summary["net_revenue"] / summary["assigned_users"]
    summary["cm_per_user"] = summary["contribution_margin"] / summary["assigned_users"]
    summary["experiment_group_display"] = summary["experiment_group"].map(
        {"control": "Control", "free_delivery": "Free Delivery"}
    )
    if set(summary["experiment_group"]) != {"control", "free_delivery"}:
        raise AssertionError("Both randomized experiment arms must be present.")
    if set(summary["experiment_group_display"]) != {"Control", "Free Delivery"}:
        raise AssertionError("Experiment arm display labels did not map correctly.")

    return summary, user_metrics


def welch_summary(control_values, treatment_values):
    control_values = np.asarray(control_values, dtype=float)
    treatment_values = np.asarray(treatment_values, dtype=float)
    difference = treatment_values.mean() - control_values.mean()
    test = stats.ttest_ind(treatment_values, control_values, equal_var=False)
    control_var = control_values.var(ddof=1)
    treatment_var = treatment_values.var(ddof=1)
    standard_error = np.sqrt(
        control_var / len(control_values) + treatment_var / len(treatment_values)
    )
    numerator = (
        control_var / len(control_values) + treatment_var / len(treatment_values)
    ) ** 2
    denominator = (
        (control_var / len(control_values)) ** 2 / (len(control_values) - 1)
        + (treatment_var / len(treatment_values)) ** 2 / (len(treatment_values) - 1)
    )
    degrees_freedom = numerator / denominator if denominator else np.inf
    margin = stats.t.ppf(0.975, degrees_freedom) * standard_error
    return difference, difference - margin, difference + margin, test.pvalue


def newcombe_proportion_difference_ci(
    control_successes, control_total, treatment_successes, treatment_total, confidence=0.95
):
    """Newcombe-Wilson score interval for treatment minus control proportions."""
    if (
        control_total <= 0
        or treatment_total <= 0
        or not 0 <= control_successes <= control_total
        or not 0 <= treatment_successes <= treatment_total
    ):
        raise ValueError("Proportion counts must be valid and both groups non-empty.")

    z_value = stats.norm.ppf(1 - (1 - confidence) / 2)

    def wilson_interval(successes, total):
        proportion = successes / total
        z_squared = z_value ** 2
        denominator = 1 + z_squared / total
        center = (proportion + z_squared / (2 * total)) / denominator
        half_width = (
            z_value
            * np.sqrt(
                proportion * (1 - proportion) / total
                + z_squared / (4 * total ** 2)
            )
            / denominator
        )
        return center - half_width, center + half_width

    control_rate = control_successes / control_total
    treatment_rate = treatment_successes / treatment_total
    control_low, control_high = wilson_interval(control_successes, control_total)
    treatment_low, treatment_high = wilson_interval(
        treatment_successes, treatment_total
    )
    difference = treatment_rate - control_rate
    lower = difference - np.sqrt(
        (treatment_rate - treatment_low) ** 2
        + (control_high - control_rate) ** 2
    )
    upper = difference + np.sqrt(
        (treatment_high - treatment_rate) ** 2
        + (control_rate - control_low) ** 2
    )
    return difference, lower, upper


NIGHT_COLOR, DAY_COLOR, LOSS_COLOR = "#3B3F8C", "#0F8B8D", "#E0604C"
GAIN_COLOR, NAVY, MUTED, GRID = "#0F8B8D", "#14213D", "#5B6478", "#E8EAF1"

STYLE = """
<style>
.stApp, [data-testid="stHeader"] {background:#000000;}
.block-container {max-width:1280px; padding-top:2.5rem; padding-bottom:3rem;}
h1, h2, h3 {color:#FFFFFF; letter-spacing:-0.01em;}
[data-testid="stSidebar"] {background:#000000; border-right:1px solid #2A2A2A;}
.hero {background:linear-gradient(120deg,#14213D,#3B3F8C); color:#fff;
  padding:28px 32px; border-radius:16px; margin-bottom:14px;}
.hero-title {font-size:2.2rem; font-weight:700; line-height:1.2;}
.hero-sub {color:#D5D9EE; margin-top:6px;}
.verdict {background:#fff; border:1px solid #F2D3CD; border-left:6px solid #E0604C;
  padding:18px 24px; border-radius:12px; margin-bottom:18px;
  box-shadow:0 2px 10px rgba(20,33,61,.06);}
.verdict-title {font-size:1.35rem; font-weight:700; color:#B23A28;}
.verdict-text {color:#27324D; line-height:1.6; margin-top:4px;}
[data-testid="stMetric"] {background:#fff; border:1px solid #E3E6EF;
  border-top:4px solid #3B3F8C; border-radius:12px; padding:16px 18px; min-height:130px;
  box-shadow:0 2px 10px rgba(20,33,61,.06);}
[data-testid="stMetricLabel"] p {color:#5B6478; font-weight:600; white-space:normal;}
[data-testid="stMetricValue"] {color:#14213D; font-weight:700;}
[class*="st-key-kpi_loss"] [data-testid="stMetric"] {border-top-color:#E0604C;}
[class*="st-key-kpi_loss"] [data-testid="stMetricValue"] {color:#C44432;}
[class*="st-key-kpi_gain"] [data-testid="stMetric"] {border-top-color:#0F8B8D;}
[class*="st-key-kpi_gain"] [data-testid="stMetricValue"] {color:#0B7274;}
[data-testid="stPlotlyChart"] {background:#fff; border:1px solid #E3E6EF;
  border-radius:12px; padding:8px; box-shadow:0 2px 10px rgba(20,33,61,.06);
  box-sizing:border-box; overflow:hidden;}
.stTabs [data-baseweb="tab-list"] {gap:6px;}
.stTabs [data-baseweb="tab"] {padding:8px 16px; border-radius:8px 8px 0 0;}
.stTabs [aria-selected="true"] {background:#1C1C1C; font-weight:700;}
[data-testid="stTable"] {background:#fff; border:1px solid #E3E6EF;
  border-radius:12px; padding:8px; overflow-x:auto;}
[data-testid="stTable"] th {background:#EEF0F8; color:#14213D;}
[data-testid="stTable"] td, [data-testid="stTable"] td * {color:#14213D;}
[data-testid="stExpander"] {border-radius:12px;}
@media (max-width:640px) {
  .hero {padding:20px;} .hero-title {font-size:1.6rem;}
}
</style>
"""
BAND_NAMES = {"Night 00-04": "Night (12-4 AM)", "Day 04-23": "Day (4 AM-12 AM)"}
BAND_COLORS = {"Night (12-4 AM)": NIGHT_COLOR, "Day (4 AM-12 AM)": DAY_COLOR}


def bar(data, x, y, title, text=".2f", **kwargs):
    """One consistent bar chart style for the whole dashboard."""
    fig = px.bar(data, x=x, y=y, title=title, text_auto=text, **kwargs)
    fig.update_layout(
        showlegend=False, xaxis_title=None, yaxis_title=None,
        height=340, margin=dict(l=16, r=16, t=56, b=16),
        paper_bgcolor="#FFFFFF", plot_bgcolor="#FFFFFF",
        title_font=dict(size=16, color=NAVY), font=dict(color=MUTED),
        bargap=0.4,
    )
    fig.update_xaxes(showgrid=False, tickfont=dict(color=MUTED))
    fig.update_yaxes(gridcolor=GRID, zerolinecolor="#AAB0C0",
                     tickfont=dict(color=MUTED))
    return fig


def colour_by_sign(fig):
    """Teal for gains and coral for losses. Changes colour only."""
    fig.for_each_trace(lambda t: t.update(
        marker_color=[GAIN_COLOR if v >= 0 else LOSS_COLOR for v in t.y]))
    return fig


def show(column, fig):
    column.plotly_chart(fig, use_container_width=True)


def band_chart(data, y, title, text=".2f"):
    return bar(data, "band", y, title, text, color="band",
               color_discrete_map=BAND_COLORS)


@st.cache_resource(show_spinner="Loading order data...")
def prepare():
    """Run the full-period calculations once and share them with all visitors."""
    orders, experiment, customers, stores, rider_cost, cost_sheet = load_data()

    # ---------- Calculations for the full launch period ----------
    validated = orders.loc[within_observation_period(orders)].copy()
    refunds = orders[orders["status"].eq("REFUNDED")]
    if refunds.empty:
        st.error("The cleaned data has no REFUNDED rows, so net GMV cannot be computed.")
        st.stop()
    # A refund row is "<order_id>-R"; attach it to its original order
    refund_by_order = refunds.set_index(
        refunds["order_id"].str.removesuffix("-R")
    )["gmv"].abs()
    validated["refund_gmv"] = validated["order_id"].map(refund_by_order).fillna(0)

    # Night store cost is split over each store-night's delivered + cancelled orders
    night_activity = validated[
        validated["status"].isin(["DELIVERED", "CANCELLED"])
        & validated["night_exact"]
        & validated["night_enabled"]
    ]
    genuine_counts = night_activity.groupby(
        ["store_id", "order_date"]
    ).size().rename("genuine_night_orders").reset_index()

    store_nights = int(stores["night_enabled"].astype(bool).sum()) * len(
        pd.date_range(LAUNCH_DATE, OBSERVATION_END)
    )
    store_cost = store_nights * cost_sheet["night_store_cost_per_store_per_night_inr"]
    # Every store-night had at least one order, so no cost is left unallocated
    assert store_nights == VALIDATED_STORE_NIGHTS == len(genuine_counts)

    delivered_all = apply_unit_economics(
        validated[validated["status"].eq("DELIVERED")],
        rider_cost, cost_sheet, genuine_counts=genuine_counts,
    )
    cancelled = night_activity[night_activity["status"].eq("CANCELLED")].merge(
        genuine_counts, on=["store_id", "order_date"], how="left"
    )
    cancelled["cancelled_cost"] = (
        cost_sheet["night_store_cost_per_store_per_night_inr"]
        / cancelled["genuine_night_orders"]
    )
    night_all = delivered_all[delivered_all["night_exact"]]
    day_all = delivered_all[~delivered_all["night_exact"]]
    night_cm = (
        night_all["contribution_margin"].sum() - cancelled["cancelled_cost"].sum()
    ) / len(night_all)
    day_cm = day_all["contribution_margin"].mean()

    summary, users = compute_experiment_metrics(
        validated, experiment, rider_cost, cost_sheet, genuine_counts
    )
    arm = summary.set_index("experiment_group")
    control, free = arm.loc["control"], arm.loc["free_delivery"]
    lift = (free["delivered_per_user"] / control["delivered_per_user"] - 1) * 100

    night_by_customer = night_all["customer_id"].value_counts()
    night_repeat = (night_by_customer >= 2).mean() * 100
    night_share = len(night_all) / len(delivered_all) * 100

    city_night = night_all.groupby("city")["contribution_margin"].agg(["sum", "count"])
    city_night_cm = (
        (city_night["sum"] - cancelled.groupby("city")["cancelled_cost"].sum())
        / city_night["count"]
    ).sort_values()

    # Keep only the columns used by the charts, so large tables can be freed
    delivered_all = delivered_all[[
        "order_id", "customer_id", "city", "week_label", "hour_band",
        "experiment_group", "night_exact", "gmv", "refund_gmv",
        "contribution_margin", "delivered_minutes", "promised_minutes",
    ]]
    cancelled = cancelled[[
        "city", "week_label", "hour_band", "experiment_group", "cancelled_cost",
    ]]
    night_all = delivered_all[delivered_all["night_exact"]]
    day_all = delivered_all[~delivered_all["night_exact"]]
    return dict(
        delivered_total=int(orders["status"].eq("DELIVERED").sum()),
        city_options=sorted(validated["city"].unique()),
        week_options=sorted(validated["week_label"].unique()),
        delivered_all=delivered_all, cancelled=cancelled,
        night_all=night_all, day_all=day_all, summary=summary, users=users,
        control=control, free=free, lift=lift, night_cm=night_cm,
        day_cm=day_cm, night_repeat=night_repeat, night_share=night_share,
        city_night_cm=city_night_cm, store_nights=store_nights,
        store_cost=store_cost,
    )


prepared = prepare()
delivered_total = prepared["delivered_total"]
city_options = prepared["city_options"]
week_options = prepared["week_options"]
delivered_all = prepared["delivered_all"]
cancelled = prepared["cancelled"]
night_all = prepared["night_all"]
day_all = prepared["day_all"]
summary = prepared["summary"]
users = prepared["users"]
control = prepared["control"]
free = prepared["free"]
lift = prepared["lift"]
night_cm = prepared["night_cm"]
day_cm = prepared["day_cm"]
night_repeat = prepared["night_repeat"]
night_share = prepared["night_share"]
city_night_cm = prepared["city_night_cm"]
store_nights = prepared["store_nights"]
store_cost = prepared["store_cost"]

# ---------- Header and verdict ----------
st.markdown(STYLE, unsafe_allow_html=True)
st.markdown(
    """<div class="hero"><div class="hero-title">Zippto Night Owl</div>
    <div class="hero-sub">Are late-night orders making or losing money?
    28 September to 22 November 2026, delivered orders.</div></div>""",
    unsafe_allow_html=True,
)
st.markdown(
    f"""<div class="verdict">
    <div class="verdict-title">Nights lose money today</div>
    <div class="verdict-text">Each night order loses
    ₹{abs(night_cm):,.2f}, while each day order earns ₹{day_cm:,.2f}.
    Free delivery brings {lift:.2f}% more night orders, but loses more money.
    </div></div>""",
    unsafe_allow_html=True,
)
k1, k2, k3, k4 = st.columns(4)
k1.container(key="kpi_loss").metric("Profit per night order", f"-₹{abs(night_cm):,.2f}")
k2.container(key="kpi_gain").metric("Profit per day order", f"₹{day_cm:,.2f}")
k3.metric("Orders placed at night", f"{night_share:.2f}%")
k4.metric("Night customers who came back", f"{night_repeat:.2f}%")

# ---------- Filters ----------
st.sidebar.header("Filters")
st.sidebar.caption("Filters change the Profit, Service and Cities tabs.")
cities = st.sidebar.multiselect("City", city_options, default=city_options)
first_week, last_week = st.sidebar.select_slider(
    "Weeks (start date)", options=week_options,
    value=(week_options[0], week_options[-1]),
)
band_choice = st.sidebar.selectbox("Time of day", ["All"] + list(BAND_NAMES.values()))
group_choice = st.sidebar.selectbox(
    "Experiment group", ["All", "Control", "Free Delivery"]
)


def apply_filters(data):
    data = data[data["city"].isin(cities)
                & data["week_label"].between(first_week, last_week)]
    if band_choice != "All":
        data = data[data["hour_band"].map(BAND_NAMES) == band_choice]
    if group_choice != "All":
        code = "control" if group_choice == "Control" else "free_delivery"
        data = data[data["experiment_group"] == code]
    return data


delivered = apply_filters(delivered_all).copy()
extra_cost = apply_filters(cancelled)
delivered["band"] = delivered["hour_band"].map(BAND_NAMES)
delivered["on_time"] = delivered["delivered_minutes"] <= delivered["promised_minutes"]

tab_money, tab_service, tab_city, tab_test, tab_answers = st.tabs(
    ["Profit", "Orders and service", "Cities", "Free delivery test", "12 answers"]
)

if delivered.empty:
    for tab in (tab_money, tab_service, tab_city):
        tab.info("No orders match these filters. Choose a city or widen the weeks.")
else:
    bands = delivered.groupby("band").agg(
        orders=("order_id", "count"), gmv=("gmv", "sum"),
        refund=("refund_gmv", "sum"), cm=("contribution_margin", "sum"),
        on_time=("on_time", "mean"),
    ).reset_index()
    night_row = bands["band"].eq(BAND_NAMES["Night 00-04"])
    bands.loc[night_row, "cm"] -= extra_cost["cancelled_cost"].sum()
    bands["profit"] = bands["cm"] / bands["orders"]
    bands["aov"] = bands["gmv"] / bands["orders"]
    bands["refund_rate"] = bands["refund"] / bands["gmv"] * 100
    bands["on_time"] *= 100

    with tab_money:
        a, b, c = st.columns(3)
        a.metric("Delivered orders", f"{len(delivered):,}")
        b.metric("Net GMV (after refunds)",
                 f"₹{(delivered['gmv'].sum() - delivered['refund_gmv'].sum()) / 1e6:,.2f}M")
        c.metric("Profit per order", f"₹{bands['cm'].sum() / len(delivered):,.2f}")
        left, right = st.columns(2)
        show(left, colour_by_sign(band_chart(bands, "profit", "Profit per order (₹)")))
        show(right, band_chart(bands, "aov", "Average order value (₹)"))
        st.caption("Profit = 22% of (order value - discount) + delivery fee, "
                   "minus rider, packaging and night store cost.")

    with tab_service:
        left, right = st.columns(2)
        show(left, band_chart(bands, "orders", "Delivered orders", ",d"))
        show(right, band_chart(bands, "on_time", "Delivered on time (%)"))
        left, right = st.columns(2)
        show(left, band_chart(bands, "refund_rate", "Refunded value (% of GMV)"))
        right.metric("Night customers with 2 or more night orders",
                     f"{night_repeat:.2f}%")
        right.caption("Whole launch period. Filters do not change this number.")

    with tab_city:
        city = delivered.groupby("city")[["gmv", "refund_gmv"]].sum()
        city["net"] = (city["gmv"] - city["refund_gmv"]) / 1e6
        night_part = delivered[delivered["night_exact"]].groupby("city")[
            "contribution_margin"].agg(["sum", "count"])
        night_city = (
            (night_part["sum"]
             - extra_cost.groupby("city")["cancelled_cost"].sum()
               .reindex(night_part.index).fillna(0))
            / night_part["count"]
        ).rename("profit").reset_index()
        left, right = st.columns(2)
        show(left, bar(city.sort_values("net", ascending=False).reset_index(),
                       "city", "net", "Net GMV by city (₹ million)",
                       color_discrete_sequence=[NIGHT_COLOR]))
        if night_city.empty:
            right.info("Choose night or all hours to see night profit by city.")
        else:
            show(right, colour_by_sign(bar(
                night_city.sort_values("profit"), "city", "profit",
                "Night profit per order by city (₹)")))

with tab_test:
    st.subheader("Free delivery brought more orders and bigger losses")
    st.caption("All 42,000 assigned users, including those who never ordered "
               "at night. Filters do not change this tab.")
    test = summary.assign(group=summary["experiment_group_display"])
    left, right = st.columns(2)
    show(left, bar(test, "group", "delivered_per_user",
                   "Night orders per user", ".3f",
                   color="group", color_discrete_map={
                       "Control": "#8B93AD", "Free Delivery": NIGHT_COLOR}))
    show(right, colour_by_sign(bar(test, "group", "cm_per_user",
                                   "Night profit per user (₹)", ".2f")))
    a, b = st.columns(2)
    a.container(key="kpi_gain_test").metric("More night orders", f"+{lift:.2f}%")
    b.container(key="kpi_loss_test").metric("Change in profit per user",
             f"-₹{control['cm_per_user'] - free['cm_per_user']:,.2f}")
    with st.expander("Statistical tests"):
        rows = []
        for label, field in [("Delivered night orders per user", "delivered_orders"),
                             ("Including cancelled orders", "genuine_orders"),
                             ("Net revenue per user (₹)", "net_revenue"),
                             ("Night profit per user (₹)", "contribution_margin")]:
            c_values = users.loc[users["experiment_group"] == "control", field]
            f_values = users.loc[users["experiment_group"] == "free_delivery", field]
            diff, low, high, p = welch_summary(c_values, f_values)
            rows.append([label, c_values.mean(), f_values.mean(), diff,
                         f"{low:.3f} to {high:.3f}", f"{p:.4f}"])
        _, low, high = newcombe_proportion_difference_ci(
            int(control["converters"]), int(control["assigned_users"]),
            int(free["converters"]), int(free["assigned_users"]),
        )
        p = stats.chi2_contingency(
            [[x["converters"], x["assigned_users"] - x["converters"]]
             for x in (control, free)], correction=False).pvalue
        rows.append(["Users who ordered at night (%)",
                     control["conversion_rate"] * 100, free["conversion_rate"] * 100,
                     (free["conversion_rate"] - control["conversion_rate"]) * 100,
                     f"{low * 100:.3f} to {high * 100:.3f}", f"{p:.4f}"])
        st.dataframe(pd.DataFrame(rows, columns=[
            "Measure", "Control", "Free delivery", "Difference",
            "95% interval", "p-value"]), hide_index=True, use_container_width=True)

with tab_answers:
    full = delivered_all.groupby("city")[["gmv", "refund_gmv"]].sum()
    ranked = (full["gmv"] - full["refund_gmv"]).sort_values(ascending=False)
    rate = lambda d: d["refund_gmv"].sum() / d["gmv"].sum() * 100
    on_time = lambda d: (d["delivered_minutes"] <= d["promised_minutes"]).mean() * 100
    answers = [
        ("Delivered orders, all 16 weeks",
         f"{delivered_total:,}"),
        ("Net GMV by city since launch",
         ", ".join(f"{i} ₹{v / 1e6:.2f}M" for i, v in ranked.items())),
        ("Night share of orders", f"{night_share:.2f}%"),
        ("Average order value",
         f"Night ₹{night_all['gmv'].mean():.2f}, day ₹{day_all['gmv'].mean():.2f}"),
        ("On-time delivery",
         f"Night {on_time(night_all):.2f}%, day {on_time(day_all):.2f}%"),
        ("Contribution margin per order",
         f"Night ₹{night_cm:.2f}, day ₹{day_cm:.2f}"),
        ("Worst city at night",
         f"{city_night_cm.index[0]}, ₹{city_night_cm.iloc[0]:.2f}"),
        ("Night repeat rate", f"{night_repeat:.2f}%"),
        ("Refund rate",
         f"Night {rate(night_all):.2f}%, day {rate(day_all):.2f}%"),
        ("Duplicate rows removed (from the cleaning notebook)", "3,702"),
        ("Raw rows stamped in UTC (from the cleaning notebook)", "102,224"),
        ("Night orders per user",
         f"Control {control['delivered_per_user']:.3f}, free delivery "
         f"{free['delivered_per_user']:.3f}, lift {lift:.2f}%"),
    ]
    st.table(pd.DataFrame(answers, columns=["Question", "Answer"],
                          index=range(1, 13)))
    st.caption(f"Night store cost: {store_nights} store-nights, ₹{store_cost:,.0f}.")