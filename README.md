# Warehouse Inbound Analytics (MariaDB Star Schema)

SQL data warehouse project built on a year of warehouse inbound operations (`2026-01-02` to `2026-12-21`, with PO release dates starting `2025-11-09`). The goal was simple: take messy flat inbound logs, split them cleanly into PO-level and trip-level facts, load them into a normalized MariaDB star schema (`inbound_db`), and track fill rate, dock delays, receiving SLAs, and data quality anomalies without double-counting.

## Why Two Fact Tables

In the raw export, one row represents one Purchase Order (PO), even when multiple POs share the same truck (`trip_id`, anywhere from 1 to 46 POs per trip). Running `AVG(waiting_time_min)` or counting delayed trips directly on the PO table over-weights big multi-PO deliveries.

To fix that, the schema splits the data into two grains:
- `fact_inbound_trip` (1,181 rows) — one row per truck arrival (`trip_id`). Used for trip counts, delay reasons, waiting time, and unloading time.
- `fact_inbound_po` (2,130 rows) — one row per PO / ASN (`po_number`, unique `asn_no`). Used for quantities, fill rate, damage rate, putaway/GRN timing, and receiving SLAs.

Three modeling decisions came straight from checking the actual data before writing the DDL:
- `category_id` lives on `fact_inbound_po`, not `dim_brand`, because `Brand Y` and `Brand Z` both appear under `FMCG` and `Home Living`.
- `warehouse_id` lives on the fact tables, not `dim_supplier`, because `Supplier_02`, `Supplier_15`, and `Supplier_17` deliver to both warehouses.
- `truck_type_id` lives on the fact tables, not a fleet dimension, because 66 of 569 `fleet_id` values were recorded with more than one truck type across trips.

## Schema Diagram

![Star Schema ERD](docs/erd_star_schema.png)

*(If setting up this repo from scratch, place the exported ERD diagram at `docs/erd_star_schema.png`.)*

Tables in `inbound_db`:
- **Fact tables (2):** `fact_inbound_po` (2,130 rows), `fact_inbound_trip` (1,181 rows)
- **Dimension tables (8):** `dim_date` (426 rows, `2025-11-01` to `2026-12-31`), `dim_warehouse` (2), `dim_supplier` (25), `dim_brand` (27), `dim_category` (2), `dim_po_type` (8), `dim_truck_type` (17), `dim_delay_reason` (5)
- **Audit table (1):** `dq_summary_report` (10 rows, standalone, no foreign keys)

Full column definitions, types, keys, and formulas are in [DATA_DICTIONARY.md](DATA_DICTIONARY.md).

## Project Structure

```text
.
├── data/
│   ├── inbound_clean_po.csv        # Cleaned PO-level export (2,130 rows; named "inbound_clean_po (1).csv" in Drive)
│   ├── inbound_clean_trip_v2.csv   # Aggregated trip-level export (1,181 rows)
│   └── inbound_dq_summary_v2.csv   # Pre-load DQ check counts (10 rows)
├── docs/
│   └── erd_star_schema.png         # Star schema ERD
├── etl/
│   ├── 01_clean_inbound.py         # Cleans raw inbound logs into CSV exports
│   └── 02_load_staging.py          # Loads cleaned CSVs into MariaDB staging tables
├── sql/
│   ├── 02_schema_star.sql          # DDL for dims/facts/indexes + ETL from stg_* tables
│   ├── 03_kpi_views_and_queries.sql # 6 KPI/audit views + verification queries Q1–Q8
│   └── hasil_kpi_sql.txt           # Saved MariaDB CLI output from running Q1–Q8
├── .env.example                    # Environment variable template for DB credentials
├── .gitignore
├── DATA_DICTIONARY.md
├── README.md
└── requirements.txt                # Python dependencies for ETL scripts
```

## Key Numbers (Verified via Q1–Q8)

### Overall Reconciliation (Q1)
- **Volume:** 2,130 POs across 1,181 trips
- **Units ordered (`qty_po`):** 19,088,159
- **Units received (`qty_rcvd` / `good_rcv_qty`):** 16,026,114 (**83.96%** fill rate)
- **Damaged units (`qty_damage`):** 14,730 (**0.0918%** gross damage rate)
- **Not delivered (`items_didnt_come`):** 3,047,315
- **PO vs. Trip sum variance:** 0 across `qty_po`, `qty_rcvd`, and `qty_damage`
- **Schedule accuracy (On Time):** 71.50% | **SLA unloading to received:** 88.73% | **SLA receiving:** 89.48%
- **Delayed trips:** 153 / 1,181 (**12.96%**)

### Warehouse Comparison (Q3)

| Warehouse | POs | Trips | Total Qty PO | Fill Rate | On-Time Sched | Delayed Trips | Avg Wait (min) | Avg Unload (min) | SLA Unload->Rcvd | SLA Receiving | Multi-Truck Trips |
| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `WH-BKS-01` | 734 | 365 | 10,902,518 | 79.10% | 77.11% | 75 (20.55%) | 83.0 | 113.5 | 90.87% | 92.51% | 5 |
| `WH-JKT-01` | 1,396 | 816 | 8,185,641 | 90.43% | 68.55% | 78 (9.56%) | 44.9 | 208.0 | 87.61% | 87.89% | 3 |

Note: averages for waiting and unloading are pulled upward by multi-day outliers (max trip unloading is 31,841 min). See Q5 below for medians and P90s.

### Main Findings
1. **Two warehouses, two different bottlenecks.** `WH-BKS-01` handles 57.1% of total unit volume with larger orders (14,854 units/PO, 2.01 PO/trip), which shows up as longer dock queues (20.55% delayed trips, 83.0 min average wait) and a lower fill rate (79.10%). `WH-JKT-01` handles more frequent deliveries (1,396 POs, 816 trips) at a 90.43% fill rate, but average unloading takes nearly twice as long (208.0 min vs. 113.5 min).
2. **Off-hours arrivals trigger stacked delays.** `Menunggu Antrian` (queue wait) is the largest single delay reason at 65 trips (42.5%), followed by `Menunggu Mobil/Customer` (38, 24.8%), `Kedatangan di Luar Jam Ops` (off-hours arrival, 34, 22.2%), `Proses QC` (8, 5.2%), and `Lainnya` (8, 5.2%). Even though off-hours arrivals are third in count, they account for **10 of the 16** trips that recorded more than one delay reason.
3. **Admin/GRN lag outweighs dock waiting.** Across all stages (Q5), median/P90 durations are:
   - Waiting (Trip): **3.35 / 183.00 min**
   - Unloading (Trip): **64.00 / 296.00 min**
   - Received to putaway (PO): **82.67 / 371.08 min**
   - Start unloading to GRN (PO): **298.10 / 1,085.18 min**
4. **Migrasi POs drag down SLA scores.** Out of 8 PO types (Q6), `Migrasi` (133 POs) has the worst SLA unloading-to-received (**39.10%**) and SLA receiving (**43.61%**), with a median start-unloading-to-GRN time of 1,230.75 min (P90: 4,269.80 min). `Partial` (48 POs) and `Reclass` (5 POs) hit 100.00% on both SLAs.
5. **High trip count did not match high fill rate in July.** `2026-03` had the most POs (272 POs, 2.54 PO/trip). `2026-07` had the most trips (120) and the lowest delay rate (3.33%), yet fill rate dropped to its lowest point of the year (**72.11%**). `2026-11` posted the best fill rate (**94.69%**) and on-time schedule rate (**79.35%**).
6. **Heavy supplier concentration.** `Supplier_02` (618 POs) and `Supplier_15` (326 POs) make up 44.3% of POs, **81.8%** of total `qty_po`, and **63.8%** of damaged units. Outside those two, `Supplier_24` (1,238,819 units) lagged on schedule accuracy (**37.65%**) and receiving SLA (**69.41%**). `Supplier_17` (**0.4955%**) and `Supplier_07` (**0.3916%**) had the highest gross damage rates in the top 10 by PO count.

## Data Quality Audit (Q8 — Live Views)

Instead of dropping bad timestamps or hiding weird formulas, the pipeline flags them in the fact tables and checks them directly via `vw_dq_audit_live`:

| Check | Rows | % of Rows | Grain |
| :--- | ---: | ---: | :--- |
| Qty mismatch (`qty_po != good + damage + didnt_come`) | 0 | 0.00% | PO |
| Negative PO lead time (`actual < release`) | 26 | 1.22% | PO |
| GRN timestamp before finished unloading | 57 | 2.68% | PO |
| ASN close before truck arrived | 1 | 0.05% | PO |
| Unloading duration > 24h (1,440 min) | 35 | 1.64% | PO |
| Unloading duration > 24h (1,440 min) | 9 | 0.76% | Trip |
| Raw `damage_rate_pct` > 100% (formula anomaly) | 1 | 0.05% | PO |

That single >100% raw damage row is `PO-847` (`qty_po = 686`, `good_rcv_qty = 82`, `qty_damage = 604`). The source sheet calculated `qty_damage / good_rcv_qty * 100`, which gives **736.59%**. Keeping `raw_damage_rate_pct` for audit and adding `gross_damage_rate_pct` (`qty_damage / (good_rcv_qty + qty_damage) * 100`) corrects it to **88.05%**.

## SQL Views Built (`03_kpi_views_and_queries.sql`)

| View | Purpose |
| :--- | :--- |
| `vw_kpi_monthly` | Monthly PO/trip counts, PO-per-trip ratio, fill rate, on-time schedule %, delayed trip % |
| `vw_kpi_warehouse` | Side-by-side warehouse volume, fill rate, delays, wait/unload averages, SLA %, multi-truck trips |
| `vw_kpi_supplier_scorecard` | Supplier-level POs, volume, fill rate, schedule accuracy, SLAs, damage count, gross damage % |
| `vw_kpi_delay_reasons` | Unique delayed trip counts, share of delays, and multi-reason flag count per category |
| `vw_kpi_po_type` | PO count, SLA %, and median/P90 unloading-to-GRN minutes using `ROW_NUMBER()` + `CEIL()` |
| `vw_dq_audit_live` | Live anomaly counts across `fact_inbound_po` and `fact_inbound_trip` |

## How to Run Locally (MariaDB 10.6+)

`02_schema_star.sql` runs `USE inbound_db;` and populates the dimensions and facts from three staging tables (`stg_inbound_po`, `stg_inbound_trip`, `stg_dq_summary`).

1. Create the database:
   ```sql
   CREATE DATABASE IF NOT EXISTS inbound_db
     CHARACTER SET utf8mb4
     COLLATE utf8mb4_unicode_ci;
   ```
2. Load the three cleaned CSV files into `inbound_db.stg_inbound_po`, `inbound_db.stg_inbound_trip`, and `inbound_db.stg_dq_summary` (for example via Python/SQLAlchemy in Colab, DBeaver CSV import, or `LOAD DATA LOCAL INFILE`).
3. Build the star schema and load the tables:
   ```bash
   mariadb -u <user> -p inbound_db < sql/02_schema_star.sql
   ```
4. Create the KPI/audit views and run Q1–Q8:
   ```bash
   mariadb -u <user> -p inbound_db < sql/03_kpi_views_and_queries.sql > sql/hasil_kpi_sql.txt
   ```

*Percentile note:* MariaDB does not expose PostgreSQL-style `PERCENTILE_CONT` in standard window syntax, so Q5 and `vw_kpi_po_type` compute discrete P50 and P90 using `ROW_NUMBER()` and `CEIL(p * COUNT(*))`.
