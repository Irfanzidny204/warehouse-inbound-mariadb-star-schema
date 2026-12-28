"""Load cleaned inbound CSV files into MariaDB staging tables (stg_*).

Reads database credentials from environment variables (or a local .env file):
  DB_USER, DB_PASS (required)
  DB_HOST (default: 127.0.0.1)
  DB_PORT (default: 3306)
  DB_NAME (default: inbound_db)
  DATA_DIR (default: data)

Usage:
  cp .env.example .env   # then fill in your local credentials
  python etl/02_load_staging.py
"""

from __future__ import annotations

import os
from pathlib import Path

import pandas as pd
from dotenv import load_dotenv
from sqlalchemy import DATE, create_engine, text
from sqlalchemy.dialects.mysql import TINYINT
from sqlalchemy.engine import URL

BOOL_MAP = {
    True: 1, False: 0,
    "True": 1, "False": 0,
    "TRUE": 1, "FALSE": 0,
    "true": 1, "false": 0,
    1: 1, 0: 0, "1": 1, "0": 0,
}

PO_BOOL_COLS = [
    "accuracy_schedule_bool",
    "flag_qty_mismatch",
    "flag_over_delivery",
    "flag_damage_mismatch",
    "flag_negative_duration",
    "is_multi_truck",
    "flag_neg_lead_time",
]
PO_DATE_COLS = ["po_date_release", "plan_schedule_date", "actual_inbound_date"]
PO_TS_COLS = [
    "ts_truck_arrived",
    "ts_start_unloading",
    "ts_finished_unloading",
    "ts_grn_asn",
    "ts_start_received",
    "ts_start_putaway",
    "ts_asn_close",
]

TRIP_BOOL_COLS = ["has_multi_delay_reason", "is_multi_truck"]
TRIP_DATE_COLS = ["actual_inbound_date"]
TRIP_TS_COLS = ["ts_truck_arrived", "ts_start_unloading", "ts_finished_unloading"]


def build_engine():
    """Create a SQLAlchemy MariaDB engine using environment variables."""
    db_user = os.getenv("DB_USER")
    db_pass = os.getenv("DB_PASS")
    if not db_user or db_pass is None:
        raise EnvironmentError(
            "Missing DB_USER or DB_PASS environment variables. "
            "Copy .env.example to .env and configure your MariaDB credentials."
        )

    db_url = URL.create(
        drivername="mysql+pymysql",
        username=db_user,
        password=db_pass,
        host=os.getenv("DB_HOST", "127.0.0.1"),
        port=int(os.getenv("DB_PORT", "3306")),
        database=os.getenv("DB_NAME", "inbound_db"),
        query={"charset": "utf8mb4"},
    )
    return create_engine(db_url, pool_pre_ping=True)


def prepare_dataframe(
    df: pd.DataFrame,
    bool_cols: list[str],
    date_cols: list[str],
    ts_cols: list[str],
) -> tuple[pd.DataFrame, dict]:
    """Cast boolean and date/timestamp columns and return explicit SQLAlchemy dtypes."""
    df = df.copy()
    for col in bool_cols:
        if col in df.columns:
            df[col] = df[col].map(BOOL_MAP)

    for col in date_cols + ts_cols:
        if col in df.columns:
            df[col] = pd.to_datetime(df[col], errors="coerce")

    dtypes: dict = {col: TINYINT() for col in bool_cols if col in df.columns}
    dtypes.update({col: DATE() for col in date_cols if col in df.columns})
    return df, dtypes


def load_staging_tables(data_dir: Path, engine) -> None:
    """Read cleaned CSVs from data_dir and replace MariaDB staging tables."""
    po_path = data_dir / "inbound_clean_po.csv"
    trip_path = data_dir / "inbound_clean_trip_v2.csv"
    dq_path = data_dir / "inbound_dq_summary_v2.csv"

    for path in (po_path, trip_path, dq_path):
        if not path.exists():
            raise FileNotFoundError(
                f"Required CSV not found: {path}. Check DATA_DIR or run etl/01_clean_inbound.py first."
            )

    df_po, po_dtypes = prepare_dataframe(
        pd.read_csv(po_path), PO_BOOL_COLS, PO_DATE_COLS, PO_TS_COLS
    )
    df_trip, trip_dtypes = prepare_dataframe(
        pd.read_csv(trip_path), TRIP_BOOL_COLS, TRIP_DATE_COLS, TRIP_TS_COLS
    )
    df_dq = pd.read_csv(dq_path)

    df_po.to_sql("stg_inbound_po", engine, if_exists="replace", index=False, dtype=po_dtypes)
    df_trip.to_sql("stg_inbound_trip", engine, if_exists="replace", index=False, dtype=trip_dtypes)
    df_dq.to_sql("stg_dq_summary", engine, if_exists="replace", index=False)

    with engine.connect() as conn:
        for table in ("stg_inbound_po", "stg_inbound_trip", "stg_dq_summary"):
            count = conn.execute(text(f"SELECT COUNT(*) FROM {table}")).scalar()
            print(f"{table}: {count:,} rows")


def main() -> None:
    load_dotenv()
    data_dir = Path(os.getenv("DATA_DIR", "data"))
    engine = build_engine()
    try:
        load_staging_tables(data_dir, engine)
    finally:
        engine.dispose()


if __name__ == "__main__":
    main()
