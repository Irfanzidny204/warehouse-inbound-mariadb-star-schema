"""Clean, validate, and aggregate raw warehouse inbound CSV data.

Produces three synchronized CSV files for MariaDB star schema loading:
  - inbound_clean_po.csv       (PO-level cleaned facts and DQ flags)
  - inbound_clean_trip_v2.csv  (Truck-arrival grain aggregated facts)
  - inbound_dq_summary_v2.csv  (10-check data quality audit summary)

Usage:
  python etl/01_clean_inbound.py
  python etl/01_clean_inbound.py --input data/raw/inbound_raw.csv --output-dir data --header-row 1 --plot
"""

from __future__ import annotations

import argparse
import os
import re
from pathlib import Path

import numpy as np
import pandas as pd


# Standardize 43 raw columns (A:AQ) into snake_case.
# Note: Raw column L ("Warehouse") actually stores anonymized brand names (Brand A..AA).
RENAME_MAP = {
    "PO Number": "po_number",
    "ASN NO": "asn_no",
    "Origin WH": "origin_wh",
    "Supplier": "supplier",
    "PO Date Release": "po_date_release",
    "Qty (pcs)": "qty_po",
    "Plan Schedule Inbound": "plan_schedule_date",
    "Tanggal Inbound": "actual_inbound_date",
    "Week": "week",
    "Month": "month",
    "Accuracy Schedule Inbound": "accuracy_schedule_raw",
    "Warehouse": "brand",
    "ASN Status": "asn_status",
    "Type": "po_type",
    "GOOD RCV QTY": "good_rcv_qty",
    "QTY DAMAGE": "qty_damage",
    "QTY RCVD": "qty_rcvd",
    "Truck Type": "truck_type",
    "POlice Number": "fleet_id",  # Anonymized fleet identifier (TRK-xxx)
    "Category (Fashion/FMCG)": "category",
    "Timestamp Truck Arrived": "ts_truck_arrived",
    "Timestamp Truck Start Unloading": "ts_start_unloading",
    "Timestamp Finished Unloading": "ts_finished_unloading",
    "Timestamp GRN/ASN": "ts_grn_asn",
    "Timestamp Start Received": "ts_start_received",
    "Timestamp Start Putaway": "ts_start_putaway",
    "Timestamp ASN Close": "ts_asn_close",
    "UNLOADING DURATION": "unloading_duration_raw",
    "WAITING TIME": "waiting_time_raw",
    "DELAY TRUCK TIME": "delay_truck_status",
    "Reason DELAY": "reason_delay",
    "TS Rcvd > Putaway": "rcvd_to_putaway_raw",
    "SLA UNLOADING RCVD": "sla_unloading_rcvd",
    "Reason LATE": "reason_late",
    "Total Items in GRN/ASN": "total_items_grn",
    "Total Items Damage": "total_items_damage",
    "Total Items Return": "total_items_return",
    "Items Didn't Come": "items_didnt_come",
    "Reject Not in PO": "reject_not_in_po",
    "REMAKS": "remarks",
    "bongkar vs GRN": "unloading_vs_grn_raw",
    "SLA PENERIMAAN BARANG": "sla_receiving",
    "Reason OUTSTANDING": "reason_outstanding",
}

NUM_COLS = [
    "qty_po",
    "good_rcv_qty",
    "qty_damage",
    "qty_rcvd",
    "total_items_grn",
    "total_items_damage",
    "total_items_return",
    "items_didnt_come",
    "reject_not_in_po",
]

DATE_COLS = ["po_date_release", "plan_schedule_date", "actual_inbound_date"]

TS_COLS = [
    "ts_truck_arrived",
    "ts_start_unloading",
    "ts_finished_unloading",
    "ts_grn_asn",
    "ts_start_received",
    "ts_start_putaway",
    "ts_asn_close",
]

DURATION_PAIRS = [
    ("unloading_duration_raw", "unloading_duration_min"),
    ("waiting_time_raw", "waiting_time_min"),
    ("rcvd_to_putaway_raw", "rcvd_to_putaway_min"),
    ("unloading_vs_grn_raw", "unloading_vs_grn_min"),
]

INDO_MONTHS = {
    "januari": "01", "jan": "01",
    "februari": "02", "pebruari": "02", "feb": "02",
    "maret": "03", "mar": "03",
    "april": "04", "apr": "04",
    "mei": "05", "may": "05",
    "juni": "06", "jun": "06",
    "juli": "07", "jul": "07",
    "agustus": "08", "agu": "08", "aug": "08",
    "september": "09", "sep": "09", "sept": "09",
    "oktober": "10", "okt": "10", "oct": "10",
    "november": "11", "nopember": "11", "nov": "11",
    "desember": "12", "des": "12", "dec": "12",
}

MISSING_TOKENS = {"", "-", "\u2013", "N/A", "n/a", "NULL", "null", "None", "nan"}


def parse_id_number(series: pd.Series) -> pd.Series:
    """Normalize Indonesian/English formatted numeric strings (e.g., '21.018', '1,500', '-')."""

    def _conv(val: object) -> float:
        s = str(val).strip()
        if s in MISSING_TOKENS:
            return 0.0
        s_clean = re.sub(r"[^\d.,-]", "", s)
        if not s_clean or s_clean == "-":
            return 0.0
        if "." in s_clean and "," in s_clean:
            if s_clean.rfind(",") > s_clean.rfind("."):
                s_clean = s_clean.replace(".", "").replace(",", ".")
            else:
                s_clean = s_clean.replace(",", "")
        elif "." in s_clean and re.fullmatch(r"-?\d{1,3}(\.\d{3})+", s_clean):
            s_clean = s_clean.replace(".", "")
        elif "," in s_clean:
            if re.fullmatch(r"-?\d{1,3}(,\d{3})+", s_clean):
                s_clean = s_clean.replace(",", "")
            else:
                s_clean = s_clean.replace(",", ".")
        num = pd.to_numeric(s_clean, errors="coerce")
        return float(num) if pd.notna(num) else np.nan

    return series.apply(_conv)


def parse_indo_date(series: pd.Series, dayfirst: bool = True) -> pd.Series:
    """Parse Indonesian dates (e.g., '24 Desember 2025'), ISO dates, and slash dates."""

    def _conv(val: object) -> pd.Timestamp:
        s = str(val).strip()
        if not s or s == "-":
            return pd.NaT
        sl = s.lower()
        m_indo = re.match(r"^(\d{1,2})\s+([a-z]+)\s+(\d{4})$", sl)
        if m_indo and m_indo.group(2) in INDO_MONTHS:
            return pd.to_datetime(
                f"{m_indo.group(3)}-{INDO_MONTHS[m_indo.group(2)]}-{int(m_indo.group(1)):02d}",
                format="%Y-%m-%d",
                errors="coerce",
            )
        if re.match(r"^\d{4}-\d{2}-\d{2}", s):
            return pd.to_datetime(s, dayfirst=False, errors="coerce")
        if re.match(r"^\d{1,2}[/-]\d{1,2}[/-]\d{2,4}$", s):
            return pd.to_datetime(s, dayfirst=dayfirst, errors="coerce")
        return pd.to_datetime(s, dayfirst=dayfirst, errors="coerce")

    return series.apply(_conv)


def parse_timestamp(series: pd.Series, dayfirst: bool = True) -> pd.Series:
    """Parse ISO, Indonesian-date, and slash/dash timestamps safely per value.

    Avoids passing dayfirst=True globally to ISO strings (which can swap YYYY-MM-DD
    month/day in pandas 2.0+).
    """

    def _conv(val: object) -> pd.Timestamp:
        s = str(val).strip()
        if not s or s in MISSING_TOKENS:
            return pd.NaT
        if re.match(r"^\d{4}-\d{2}-\d{2}", s):
            return pd.to_datetime(s, dayfirst=False, errors="coerce")
        if re.match(r"^\d{1,2}[/-]\d{1,2}[/-]\d{2,4}", s):
            return pd.to_datetime(s, dayfirst=dayfirst, errors="coerce")
        return pd.to_datetime(s, dayfirst=dayfirst, errors="coerce")

    return series.apply(_conv)


def parse_duration_minutes(series: pd.Series) -> pd.Series:
    """Convert HH:MM:SS strings (supporting >24h and negative values) into minutes."""

    def _conv(val: object) -> float:
        s = str(val).strip()
        if not s or s == "-":
            return np.nan
        sign = -1 if s.startswith("-") else 1
        parts = s.lstrip("+-").split(":")
        if len(parts) == 3:
            try:
                h, m, sec = float(parts[0]), float(parts[1]), float(parts[2])
                return sign * (h * 60.0 + m + sec / 60.0)
            except ValueError:
                return np.nan
        return np.nan

    return series.apply(_conv)


def norm_delay_reason(val: object) -> str | None:
    """Categorize free-text delay reasons.

    Labels are intentionally kept in Indonesian to match the published CSV datasets
    and dim_delay_reason values in the MariaDB star schema.
    """
    s = str(val).strip()
    sl = s.lower()
    if s in ("", "-", "nan", "None"):
        return None
    if any(k in sl for k in ("antrian", "anterian")):
        return "Menunggu Antrian"
    if any(k in sl for k in ("customer", "costumer", "cust")):
        return "Menunggu Mobil/Customer"
    if any(k in sl for k in ("jam op", "jam oprasional", "jam operasional")):
        return "Kedatangan di Luar Jam Ops"
    if "qc" in sl:
        return "Proses QC"
    return "Lainnya"


def pick_mode(series: pd.Series) -> str | float:
    """Return the most frequent non-null value in a group, or NaN if empty."""
    vals = series.dropna()
    return vals.mode().iloc[0] if not vals.empty else np.nan


def load_raw_csv(input_path: Path, header_row: int) -> pd.DataFrame:
    """Load raw CSV as strings and drop completely blank rows."""
    if not input_path.exists():
        raise FileNotFoundError(
            f"Raw input file not found: {input_path}. "
            "Place your raw CSV there or pass --input / set RAW_CSV_PATH."
        )
    df = pd.read_csv(input_path, header=header_row, dtype=str, keep_default_na=False)
    df.columns = [re.sub(r"\s+", " ", str(c)).strip() for c in df.columns]
    non_empty = df.apply(lambda row: (row.str.strip() != "").any(), axis=1)
    return df.loc[non_empty].reset_index(drop=True)


def clean_inbound(df_raw: pd.DataFrame, dayfirst: bool = True) -> tuple[pd.DataFrame, pd.DataFrame, pd.DataFrame]:
    """Run cleaning, feature engineering, trip-level aggregation, and 10-check DQ audit."""
    df_clean = df_raw.copy()
    df_clean.columns = [re.sub(r"\s+", " ", c).strip() for c in df_clean.columns]
    df_clean = df_clean.rename(columns=RENAME_MAP)

    missing_required = sorted(set(RENAME_MAP.values()) - set(df_clean.columns))
    if missing_required:
        raise ValueError(
            f"Missing expected columns after renaming: {missing_required}. "
            "Check --header-row and raw CSV headers."
        )

    for col in df_clean.columns:
        df_clean[col] = df_clean[col].astype(str).str.strip()

    # 1. Normalize quantities
    for col in NUM_COLS:
        df_clean[col] = parse_id_number(df_clean[col]).fillna(0).astype("int64")

    # 2. Parse Indonesian / ISO / slash dates
    for col in DATE_COLS:
        df_clean[col] = parse_indo_date(df_clean[col], dayfirst=dayfirst)

    # 3. Parse timestamps and HH:MM:SS durations
    for col in TS_COLS:
        df_clean[col] = parse_timestamp(df_clean[col], dayfirst=dayfirst)

    for raw_col, new_col in DURATION_PAIRS:
        df_clean[new_col] = parse_duration_minutes(df_clean[raw_col])

    # 4. Standardize booleans & cross-check durations from timestamps
    df_clean["accuracy_schedule_bool"] = (
        df_clean["accuracy_schedule_raw"].str.upper().map({"TRUE": True, "FALSE": False})
    )
    df_clean["calc_waiting_min"] = (
        df_clean["ts_start_unloading"] - df_clean["ts_truck_arrived"]
    ).dt.total_seconds() / 60.0
    df_clean["calc_unloading_min"] = (
        df_clean["ts_finished_unloading"] - df_clean["ts_start_unloading"]
    ).dt.total_seconds() / 60.0
    df_clean["calc_rcvd_to_putaway_min"] = (
        df_clean["ts_start_putaway"] - df_clean["ts_start_received"]
    ).dt.total_seconds() / 60.0

    # 5. Feature engineering & data quality flags
    df_clean["schedule_diff_days"] = (
        df_clean["actual_inbound_date"] - df_clean["plan_schedule_date"]
    ).dt.days
    df_clean["schedule_status"] = np.select(
        [
            df_clean["schedule_diff_days"].isna(),
            df_clean["schedule_diff_days"] < 0,
            df_clean["schedule_diff_days"] == 0,
            df_clean["schedule_diff_days"] > 0,
        ],
        ["Unknown", "Early", "On Time", "Late"],
        default="Unknown",
    )
    df_clean["po_lead_time_days"] = (
        df_clean["actual_inbound_date"] - df_clean["po_date_release"]
    ).dt.days

    df_clean["qty_accounted"] = (
        df_clean["good_rcv_qty"] + df_clean["qty_damage"] + df_clean["items_didnt_come"]
    )
    df_clean["qty_recon_diff"] = df_clean["qty_po"] - df_clean["qty_accounted"]
    df_clean["flag_qty_mismatch"] = df_clean["qty_recon_diff"] != 0
    df_clean["flag_over_delivery"] = df_clean["qty_rcvd"] > df_clean["qty_po"]
    df_clean["flag_damage_mismatch"] = df_clean["qty_damage"] != df_clean["total_items_damage"]
    df_clean["flag_negative_duration"] = (
        (df_clean["calc_waiting_min"] < 0)
        | (df_clean["calc_unloading_min"] < 0)
        | (df_clean["calc_rcvd_to_putaway_min"] < 0)
        | (df_clean["waiting_time_min"] < 0)
    )
    df_clean["fill_rate_pct"] = np.where(
        df_clean["qty_po"] > 0,
        df_clean["qty_rcvd"] / df_clean["qty_po"] * 100.0,
        np.nan,
    )
    # Kept as raw damage_rate_pct (qty_damage / qty_rcvd) for compatibility with 02_schema_star.sql;
    # gross_damage_rate_pct (qty_damage / (good_rcv_qty + qty_damage)) is computed in KPI reporting and SQL.
    df_clean["damage_rate_pct"] = np.where(
        df_clean["qty_rcvd"] > 0,
        df_clean["qty_damage"] / df_clean["qty_rcvd"] * 100.0,
        np.nan,
    )

    df_clean["reason_delay_cat"] = df_clean["reason_delay"].apply(norm_delay_reason)
    df_clean["is_multi_truck"] = df_clean["truck_type"].str.contains("&", na=False)
    df_clean["flag_neg_lead_time"] = df_clean["po_lead_time_days"] < 0

    # 6. Build truck-arrival grain (df_trip)
    # Fall back to po_number when arrival timestamp is missing so distinct POs do not merge.
    trip_key_base = (
        df_clean[
            [
                "actual_inbound_date",
                "origin_wh",
                "supplier",
                "truck_type",
                "fleet_id",
                "ts_truck_arrived",
                "ts_start_unloading",
            ]
        ]
        .astype(str)
        .agg("|".join, axis=1)
    )
    df_clean["trip_key"] = np.where(
        df_clean["ts_truck_arrived"].isna(),
        "MISSING|" + df_clean["po_number"],
        trip_key_base,
    )
    codes = pd.factorize(df_clean["trip_key"])[0] + 1
    df_clean["trip_id"] = pd.Series(codes, index=df_clean.index).apply(lambda x: f"TRIP-{x:04d}")

    df_trip = (
        df_clean.groupby("trip_id", as_index=False)
        .agg(
            actual_inbound_date=("actual_inbound_date", "first"),
            origin_wh=("origin_wh", "first"),
            supplier=("supplier", "first"),
            truck_type=("truck_type", "first"),
            fleet_id=("fleet_id", "first"),
            ts_truck_arrived=("ts_truck_arrived", "first"),
            ts_start_unloading=("ts_start_unloading", "first"),
            ts_finished_unloading=("ts_finished_unloading", "max"),
            waiting_time_min=("waiting_time_min", "first"),
            unloading_duration_min=("unloading_duration_min", "max"),
            delay_truck_status=("delay_truck_status", "first"),
            po_count=("po_number", "nunique"),
            total_qty_po=("qty_po", "sum"),
            total_qty_rcvd=("qty_rcvd", "sum"),
            total_qty_damage=("qty_damage", "sum"),
            reason_delay_cat=("reason_delay_cat", pick_mode),
            has_multi_delay_reason=("reason_delay_cat", lambda s: s.dropna().nunique() > 1),
            is_multi_truck=("is_multi_truck", "max"),
        )
    )

    df_clean = df_clean.drop(columns=["trip_key"])

    # 7. Synchronized 10-check DQ audit summary
    n_po = len(df_clean)
    n_trip = len(df_trip)
    checks = [
        ("Qty mismatch (PO != good + damage + didnt_come)", int(df_clean["flag_qty_mismatch"].sum()), n_po),
        ("Over-delivery (qty_rcvd > qty_po)", int(df_clean["flag_over_delivery"].sum()), n_po),
        ("Damage mismatch (qty_damage != total_items_damage)", int(df_clean["flag_damage_mismatch"].sum()), n_po),
        ("Negative duration anomaly", int(df_clean["flag_negative_duration"].sum()), n_po),
        ("Missing truck arrived timestamp", int(df_clean["ts_truck_arrived"].isna().sum()), n_po),
        ("Negative PO lead time (po_lead_time_days < 0)", int(df_clean["flag_neg_lead_time"].sum()), n_po),
        ("GRN before finished unloading (PO)", int((df_clean["ts_grn_asn"] < df_clean["ts_finished_unloading"]).sum()), n_po),
        ("ASN close before truck arrived (PO)", int((df_clean["ts_asn_close"] < df_clean["ts_truck_arrived"]).sum()), n_po),
        ("Unloading duration > 24h (PO)", int((df_clean["unloading_duration_min"] > 1440).sum()), n_po),
        ("Unloading duration > 24h (Trip)", int((df_trip["unloading_duration_min"] > 1440).sum()), n_trip),
    ]
    dq_summary = pd.DataFrame(
        [
            {
                "check_name": name,
                "row_count": cnt,
                "pct_of_rows": round(cnt / denom * 100.0, 2) if denom > 0 else 0.0,
            }
            for name, cnt, denom in checks
        ]
    )

    return df_clean, df_trip, dq_summary


def print_summary(df_clean: pd.DataFrame, df_trip: pd.DataFrame, dq_summary: pd.DataFrame) -> None:
    """Print operational KPIs (using gross damage rate) and DQ audit summary."""
    total_qty_po = df_clean["qty_po"].sum()
    total_qty_rcvd = df_clean["qty_rcvd"].sum()
    total_good = df_clean["good_rcv_qty"].sum()
    total_dmg = df_clean["qty_damage"].sum()

    fill_rate = (total_qty_rcvd / total_qty_po * 100.0) if total_qty_po > 0 else np.nan
    gross_dmg_denom = total_good + total_dmg
    gross_dmg_rate = (total_dmg / gross_dmg_denom * 100.0) if gross_dmg_denom > 0 else np.nan
    on_time_sched = (df_clean["schedule_status"] == "On Time").mean() * 100.0
    delay_trip_pct = (
        df_trip["delay_truck_status"].fillna("").str.upper().eq("DELAY").mean() * 100.0
    )

    print("=== INBOUND OPERATIONAL SUMMARY ===")
    print(f"PO rows: {len(df_clean):,} | Unique trips: {len(df_trip):,}")
    print(f"Qty PO: {total_qty_po:,} | Qty Rcvd: {total_qty_rcvd:,} | Fill Rate: {fill_rate:.2f}%")
    print(f"Damage Qty: {total_dmg:,} | Gross Damage Rate: {gross_dmg_rate:.4f}%")
    print(f"On-Time Schedule (PO): {on_time_sched:.2f}% | Delayed Trucks (Trip): {delay_trip_pct:.2f}%")

    print("\n=== SCHEDULE STATUS ===")
    print(df_clean["schedule_status"].value_counts(dropna=False).to_string())

    print("\n=== DATA QUALITY AUDIT (10 CHECKS) ===")
    print(dq_summary.to_string(index=False))

    print("\n=== PARSED DATE / TIMESTAMP NULLS (NaT) ===")
    print(df_clean[DATE_COLS + TS_COLS].isna().sum().to_string())


def save_eda_plot(df_clean: pd.DataFrame, df_trip: pd.DataFrame, plot_path: Path) -> None:
    """Save 2x2 EDA overview chart using normalized delay categories."""
    import matplotlib

    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    plot_path.parent.mkdir(parents=True, exist_ok=True)
    fig, axes = plt.subplots(2, 2, figsize=(14, 10))
    fig.suptitle("Warehouse Inbound Operations EDA (2026)", fontsize=14, fontweight="bold")

    m_po = df_clean.groupby(df_clean["actual_inbound_date"].dt.to_period("M")).size()
    m_tr = df_trip.groupby(df_trip["actual_inbound_date"].dt.to_period("M")).size()
    trend_df = pd.DataFrame({"PO": m_po, "Unique Trips": m_tr}).fillna(0)
    if not trend_df.empty:
        trend_df.index = trend_df.index.astype(str)
        trend_df.plot(kind="bar", ax=axes[0, 0], color=["#2B6CB0", "#DD6B20"])
        axes[0, 0].tick_params(axis="x", rotation=45)
    axes[0, 0].set_title("Monthly Volume: PO vs Unique Trips")
    axes[0, 0].set_xlabel("Month")
    axes[0, 0].set_ylabel("Count")
    axes[0, 0].grid(axis="y", linestyle="--", alpha=0.4)

    dur_labels = ["Waiting\n(Trip)", "Unloading\n(Trip)", "Rcvd->Putaway\n(PO)", "Unload->GRN\n(PO)"]
    dur_series = [
        df_trip["waiting_time_min"],
        df_trip["unloading_duration_min"],
        df_clean["rcvd_to_putaway_min"],
        df_clean["unloading_vs_grn_min"],
    ]
    x = np.arange(len(dur_labels))
    w = 0.36
    axes[0, 1].bar(x - w / 2, [s.median() for s in dur_series], w, label="Median (min)", color="#319795")
    axes[0, 1].bar(x + w / 2, [s.quantile(0.90) for s in dur_series], w, label="P90 (min)", color="#E53E3E")
    axes[0, 1].set_title("Duration Bottlenecks by Stage (Median vs P90)")
    axes[0, 1].set_xticks(x)
    axes[0, 1].set_xticklabels(dur_labels, fontsize=9)
    axes[0, 1].set_ylabel("Minutes")
    axes[0, 1].legend()
    axes[0, 1].grid(axis="y", linestyle="--", alpha=0.4)

    sup_ot = (
        df_clean.groupby("supplier", as_index=False)
        .agg(
            total_po=("po_number", "nunique"),
            on_time_pct=("schedule_status", lambda s: (s == "On Time").mean() * 100.0),
        )
        .sort_values("total_po", ascending=False)
        .head(10)
        .sort_values("on_time_pct", ascending=True)
    )
    axes[1, 0].barh(sup_ot["supplier"], sup_ot["on_time_pct"], color="#2F855A")
    axes[1, 0].set_title("On-Time Schedule % (Top 10 Suppliers by PO)")
    axes[1, 0].set_xlabel("% On Time")
    axes[1, 0].set_xlim(0, 105)
    axes[1, 0].grid(axis="x", linestyle="--", alpha=0.4)

    top_delay_cat = df_trip["reason_delay_cat"].dropna().value_counts().sort_values(ascending=True)
    if not top_delay_cat.empty:
        axes[1, 1].barh(top_delay_cat.index, top_delay_cat.values, color="#D69E2E")
    else:
        axes[1, 1].text(0.5, 0.5, "No delay reasons recorded", ha="center", va="center")
    axes[1, 1].set_title("Top Truck Delay Categories (Unique Trips)")
    axes[1, 1].set_xlabel("Trip Count")
    axes[1, 1].grid(axis="x", linestyle="--", alpha=0.4)

    plt.tight_layout(rect=[0, 0, 1, 0.96])
    plt.savefig(plot_path, dpi=150, bbox_inches="tight")
    plt.close(fig)
    print(f"Saved EDA chart: {plot_path}")


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Clean raw warehouse inbound CSV data.")
    parser.add_argument(
        "--input",
        type=Path,
        default=Path(os.getenv("RAW_CSV_PATH", "data/raw/inbound_raw.csv")),
        help="Path to raw inbound CSV file (default: RAW_CSV_PATH or data/raw/inbound_raw.csv).",
    )
    parser.add_argument(
        "--output-dir",
        type=Path,
        default=Path(os.getenv("DATA_DIR", "data")),
        help="Directory for cleaned CSV outputs (default: DATA_DIR or data).",
    )
    parser.add_argument(
        "--header-row",
        type=int,
        default=1,
        help="0-indexed row containing column headers (default: 1, skipping row 0 banner).",
    )
    parser.add_argument(
        "--month-first",
        action="store_true",
        help="Parse ambiguous slash dates as MM/DD/YYYY instead of DD/MM/YYYY.",
    )
    parser.add_argument(
        "--plot",
        action="store_true",
        help="Generate 2x2 EDA summary PNG chart.",
    )
    parser.add_argument(
        "--plot-path",
        type=Path,
        default=Path("docs/eda_inbound_overview_v2.png"),
        help="Output path for --plot PNG (default: docs/eda_inbound_overview_v2.png).",
    )
    return parser.parse_args()


def main() -> None:
    args = parse_args()
    df_raw = load_raw_csv(args.input, header_row=args.header_row)
    df_clean, df_trip, dq_summary = clean_inbound(df_raw, dayfirst=not args.month_first)

    args.output_dir.mkdir(parents=True, exist_ok=True)
    po_out = args.output_dir / "inbound_clean_po.csv"
    trip_out = args.output_dir / "inbound_clean_trip_v2.csv"
    dq_out = args.output_dir / "inbound_dq_summary_v2.csv"

    df_clean.to_csv(po_out, index=False)
    df_trip.to_csv(trip_out, index=False)
    dq_summary.to_csv(dq_out, index=False)

    print_summary(df_clean, df_trip, dq_summary)
    print(f"\nSaved: {po_out}, {trip_out}, {dq_out}")

    if args.plot:
        save_eda_plot(df_clean, df_trip, args.plot_path)


if __name__ == "__main__":
    main()
