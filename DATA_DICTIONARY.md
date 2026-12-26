# Data Dictionary — `inbound_db` (MariaDB)

Schema source: `02_schema_star.sql`  
Analytical views source: `03_kpi_views_and_queries.sql`  
Engine / Charset: `InnoDB` / `utf8mb4` / `utf8mb4_unicode_ci`  
Operational data window: PO release `2025-11-09` to `2026-12-18`; actual inbound `2026-01-02` to `2026-12-21`.

Several raw categorical strings remain in Indonesian to preserve the original warehouse logs. Translations are noted inline below.

---

## Dimension Tables

### `dim_date` (426 rows)
Continuous calendar covering `2025-11-01` to `2026-12-31`, generated via a recursive CTE so every `po_date_release`, `plan_schedule_date`, and `actual_inbound_date` resolves cleanly.

| Column | Type | Null | Key | Description |
| :--- | :--- | :--- | :--- | :--- |
| `date_id` | `INT` | NO | PK | Integer surrogate key in `YYYYMMDD` format. |
| `full_date` | `DATE` | NO | UK | Calendar date (`uq_dim_date_full`). |
| `year_num` | `SMALLINT` | NO | | 4-digit year. |
| `quarter_num` | `TINYINT` | NO | | Calendar quarter (`1`–`4`). |
| `month_num` | `TINYINT` | NO | | Month number (`1`–`12`). |
| `month_name` | `VARCHAR(10)` | NO | | Abbreviated month name (`Jan`–`Dec`). |
| `day_num` | `TINYINT` | NO | | Day of month (`1`–`31`). |
| `day_of_week` | `TINYINT` | NO | | MariaDB `DAYOFWEEK()` value (`1` = Sunday .. `7` = Saturday). |
| `day_name` | `VARCHAR(15)` | NO | | Full weekday name (`Monday`..`Sunday`). |
| `is_weekend` | `TINYINT(1)` | NO | | `1` for Saturday/Sunday (`day_of_week IN (1, 7)`), else `0`. |

### `dim_warehouse` (2 rows)

| Column | Type | Null | Key | Description |
| :--- | :--- | :--- | :--- | :--- |
| `warehouse_id` | `INT` | NO | PK | Auto-increment surrogate key. |
| `origin_wh_code` | `VARCHAR(20)` | NO | UK | Warehouse code (`uq_dim_wh_code`): `WH-BKS-01`, `WH-JKT-01`. |

### `dim_supplier` (25 rows)

| Column | Type | Null | Key | Description |
| :--- | :--- | :--- | :--- | :--- |
| `supplier_id` | `INT` | NO | PK | Auto-increment surrogate key. |
| `supplier_name` | `VARCHAR(50)` | NO | UK | Anonymized supplier identifier (`uq_dim_supplier_name`): `Supplier_01` to `Supplier_25`. |

### `dim_brand` (27 rows)

| Column | Type | Null | Key | Description |
| :--- | :--- | :--- | :--- | :--- |
| `brand_id` | `INT` | NO | PK | Auto-increment surrogate key. |
| `brand_name` | `VARCHAR(30)` | NO | UK | Anonymized brand name (`uq_dim_brand_name`): `Brand A` to `Brand Z`, plus `Brand AA`. |

### `dim_category` (2 rows)

| Column | Type | Null | Key | Description |
| :--- | :--- | :--- | :--- | :--- |
| `category_id` | `INT` | NO | PK | Auto-increment surrogate key. |
| `category_name` | `VARCHAR(30)` | NO | UK | Product category (`uq_dim_category_name`): `FMCG`, `Home Living`. |

### `dim_po_type` (8 rows)

| Column | Type | Null | Key | Description |
| :--- | :--- | :--- | :--- | :--- |
| `po_type_id` | `INT` | NO | PK | Auto-increment surrogate key. |
| `po_type_name` | `VARCHAR(25)` | NO | UK | PO classification (`uq_dim_po_type_name`): `Bulky`, `Crossdocking`, `Gimmick`, `Migrasi` (migration), `OOS` (out of stock), `Partial`, `Reclass`, `Single`. |

### `dim_truck_type` (17 rows)

| Column | Type | Null | Key | Description |
| :--- | :--- | :--- | :--- | :--- |
| `truck_type_id` | `INT` | NO | PK | Auto-increment surrogate key. |
| `truck_type_name` | `VARCHAR(50)` | NO | UK | Vehicle type or combined multi-truck string (`uq_dim_truck_type_name`), e.g. `BLINDVAN`, `CDD`, `CDD LONG`, `CDE`, `CONTAINER`, `FUSO`, `GRANDBOX`, `MOBIL SEDAN`, `MOTOR`, `PICK UP BOX`, `WB`, plus combinations like `CDD & CDE`, `WB & CDD`, `CDD & WB 1 & WB 2`. |

### `dim_delay_reason` (5 rows)

| Column | Type | Null | Key | Description |
| :--- | :--- | :--- | :--- | :--- |
| `delay_reason_id` | `INT` | NO | PK | Auto-increment surrogate key. |
| `reason_delay_cat` | `VARCHAR(50)` | NO | UK | Standardized delay bucket (`uq_dim_delay_reason`): `Kedatangan di Luar Jam Ops` (outside operating hours), `Lainnya` (other), `Menunggu Antrian` (waiting in queue), `Menunggu Mobil/Customer` (waiting for truck/customer), `Proses QC` (QC process). |

---

## Fact Tables

### `fact_inbound_trip` (1,181 rows)
**Grain:** One row per truck arrival (`trip_id`).  
**Indexes:** `idx_ftrip_date (inbound_date_id)`, `idx_ftrip_wh (warehouse_id)`, `idx_ftrip_supplier (supplier_id)`, `idx_ftrip_delay (delay_truck_status, delay_reason_id)`.

| Column | Type | Null | Key | Description |
| :--- | :--- | :--- | :--- | :--- |
| `trip_id` | `VARCHAR(20)` | NO | PK | Unique trip ID (`TRIP-0001` .. `TRIP-1181`). |
| `inbound_date_id` | `INT` | NO | FK | References `dim_date.date_id` (actual inbound date). |
| `warehouse_id` | `INT` | NO | FK | References `dim_warehouse.warehouse_id`. |
| `supplier_id` | `INT` | NO | FK | References `dim_supplier.supplier_id`. |
| `truck_type_id` | `INT` | NO | FK | References `dim_truck_type.truck_type_id`. |
| `delay_reason_id` | `INT` | YES | FK | References `dim_delay_reason.delay_reason_id`. `NULL` on 1,028 `NO DELAY` trips. |
| `fleet_id` | `VARCHAR(20)` | NO | | Anonymized truck/fleet code (`TRK-*`; 569 distinct values). |
| `ts_truck_arrived` | `DATETIME` | NO | | Truck gate arrival timestamp. |
| `ts_start_unloading` | `DATETIME` | NO | | Start of dock unloading. |
| `ts_finished_unloading` | `DATETIME` | NO | | Completion of dock unloading. |
| `waiting_time_min` | `DECIMAL(12,4)` | NO | | Minutes waiting: `(ts_start_unloading - ts_truck_arrived) / 60`. |
| `unloading_duration_min` | `DECIMAL(12,4)` | NO | | Unloading duration in minutes: `(ts_finished_unloading - ts_start_unloading) / 60`. Includes 9 trips > 1,440 min. |
| `delay_truck_status` | `VARCHAR(20)` | NO | | `DELAY` (153 rows) or `NO DELAY` (1,028 rows). |
| `po_count` | `INT` | NO | | Number of POs consolidated on this trip (range: `1`–`46`). |
| `total_qty_po` | `INT` | NO | | Sum of `qty_po` across POs in this trip. |
| `total_qty_rcvd` | `INT` | NO | | Sum of `qty_rcvd` across POs in this trip. |
| `total_qty_damage` | `INT` | NO | | Sum of `qty_damage` across POs in this trip. |
| `has_multi_delay_reason` | `TINYINT(1)` | NO | | `1` if POs inside this trip had more than one distinct delay reason category (16 trips). Default `0`. |
| `is_multi_truck` | `TINYINT(1)` | NO | | `1` if shipment used combined vehicles (8 trips). Default `0`. |

---

### `fact_inbound_po` (2,130 rows)
**Grain:** One row per PO / ASN (`po_number`).  
**Indexes:** `idx_fpo_trip (trip_id)`, `idx_fpo_actual_date (actual_inbound_date_id)`, `idx_fpo_wh (warehouse_id)`, `idx_fpo_supplier (supplier_id)`, `idx_fpo_po_type (po_type_id)`.

#### Keys & Attributes
| Column | Type | Null | Key | Description |
| :--- | :--- | :--- | :--- | :--- |
| `po_number` | `VARCHAR(20)` | NO | PK | Unique purchase order number (`PO-*`). |
| `asn_no` | `VARCHAR(20)` | NO | UK | Advance Shipment Notice ID (`uq_fpo_asn`). |
| `trip_id` | `VARCHAR(20)` | NO | FK | References `fact_inbound_trip.trip_id`. |
| `po_release_date_id` | `INT` | NO | FK | Role-playing FK to `dim_date.date_id` (PO release date). |
| `plan_schedule_date_id` | `INT` | NO | FK | Role-playing FK to `dim_date.date_id` (planned delivery date). |
| `actual_inbound_date_id` | `INT` | NO | FK | Role-playing FK to `dim_date.date_id` (actual inbound date). |
| `warehouse_id` | `INT` | NO | FK | References `dim_warehouse.warehouse_id`. |
| `supplier_id` | `INT` | NO | FK | References `dim_supplier.supplier_id`. |
| `brand_id` | `INT` | NO | FK | References `dim_brand.brand_id`. |
| `category_id` | `INT` | NO | FK | References `dim_category.category_id`. Placed here because `Brand Y` and `Brand Z` span both categories. |
| `po_type_id` | `INT` | NO | FK | References `dim_po_type.po_type_id`. |
| `truck_type_id` | `INT` | NO | FK | References `dim_truck_type.truck_type_id`. |
| `delay_reason_id` | `INT` | YES | FK | References `dim_delay_reason.delay_reason_id`. `NULL` on 1,784 rows without a delay category. |
| `fleet_id` | `VARCHAR(20)` | NO | | Anonymized truck/fleet code (`TRK-*`). |
| `asn_status` | `VARCHAR(20)` | NO | | ASN lifecycle status (all rows are `ASN Closed`). |

#### Quantity Measures
| Column | Type | Null | Description |
| :--- | :--- | :--- | :--- |
| `qty_po` | `INT` | NO | Ordered units on the PO (range: `1`–`192,000`). |
| `good_rcv_qty` | `INT` | NO | Good-condition units received. |
| `qty_damage` | `INT` | NO | Damaged units recorded. |
| `qty_rcvd` | `INT` | NO | Received units used for fill rate (equals `good_rcv_qty` across all 2,130 rows). |
| `total_items_grn` | `INT` | NO | GRN item count (equals `good_rcv_qty` across all 2,130 rows). |
| `total_items_damage` | `INT` | NO | Damage item count from source GRN section (reconciles 100% with `qty_damage`). |
| `total_items_return` | `INT` | NO | Returned units (`0` across all 2,130 rows). |
| `items_didnt_come` | `INT` | NO | Undelivered shortfall units. |
| `reject_not_in_po` | `INT` | NO | Rejected units not listed on the PO (non-zero on 20 rows). |
| `qty_accounted` | `INT` | NO | `good_rcv_qty + qty_damage + items_didnt_come`. |
| `qty_recon_diff` | `INT` | NO | `qty_po - qty_accounted` (`0` across all 2,130 rows). |

#### Timestamps & Durations
| Column | Type | Null | Description |
| :--- | :--- | :--- | :--- |
| `ts_truck_arrived` | `DATETIME` | NO | Truck arrival timestamp. |
| `ts_start_unloading` | `DATETIME` | NO | Unloading start timestamp. |
| `ts_finished_unloading` | `DATETIME` | NO | Unloading finish timestamp. |
| `ts_grn_asn` | `DATETIME` | NO | GRN posting timestamp (precedes `ts_finished_unloading` on 57 rows). |
| `ts_start_received` | `DATETIME` | NO | Receiving scan start timestamp. |
| `ts_start_putaway` | `DATETIME` | NO | Putaway start timestamp. |
| `ts_asn_close` | `DATETIME` | NO | ASN closing timestamp (precedes `ts_truck_arrived` on 1 row). |
| `waiting_time_min` | `DECIMAL(12,4)` | NO | `(ts_start_unloading - ts_truck_arrived) / 60`. |
| `unloading_duration_min` | `DECIMAL(12,4)` | NO | `(ts_finished_unloading - ts_start_unloading) / 60`. Includes 35 PO rows > 1,440 min. |
| `rcvd_to_putaway_min` | `DECIMAL(12,4)` | NO | `(ts_start_putaway - ts_start_received) / 60`. |
| `unloading_vs_grn_min` | `DECIMAL(12,4)` | NO | `(ts_grn_asn - ts_start_unloading) / 60`. |

#### Schedule, SLA & Rate Metrics
| Column | Type | Null | Description |
| :--- | :--- | :--- | :--- |
| `schedule_diff_days` | `INT` | NO | `actual_inbound_date - plan_schedule_date` (negative = early, `0` = on time, positive = late). |
| `schedule_status` | `VARCHAR(20)` | NO | `Early` (234 rows, -12 to -1 days), `On Time` (1,523 rows, 0), or `Late` (373 rows, +1 to +27 days). |
| `accuracy_schedule_bool` | `TINYINT(1)` | NO | `1` when `schedule_status = 'On Time'`, else `0`. |
| `po_lead_time_days` | `INT` | NO | `actual_inbound_date - po_date_release` (range: `-5` to `73`; 26 negative rows flagged). |
| `delay_truck_status` | `VARCHAR(20)` | NO | `DELAY` or `NO DELAY` (inherited from truck movement). |
| `sla_unloading_rcvd` | `VARCHAR(20)` | NO | `ON TIME` (1,890 rows) or `LATE` (240 rows). |
| `sla_receiving` | `VARCHAR(20)` | NO | `ON TIME` (1,906 rows) or `OUTSTANDING` (224 rows). |
| `fill_rate_pct` | `DECIMAL(7,4)` | NO | `qty_rcvd / qty_po * 100`. |
| `gross_damage_rate_pct` | `DECIMAL(10,4)` | YES | Corrected damage rate: `ROUND(qty_damage * 100.0 / NULLIF(good_rcv_qty + qty_damage, 0), 4)`. `NULL` on 1 row where both are 0. Max `100.0000`. |
| `raw_damage_rate_pct` | `DECIMAL(10,4)` | YES | Original source formula `qty_damage / good_rcv_qty * 100` kept for audit. `NULL` on 6 rows where `good_rcv_qty = 0`. Hits `736.5854` on `PO-847`. |

#### Flags & Free-Text Notes
| Column | Type | Null | Description |
| :--- | :--- | :--- | :--- |
| `flag_qty_mismatch` | `TINYINT(1)` | NO | `1` if `qty_recon_diff != 0` (0 rows). Default `0`. |
| `flag_over_delivery` | `TINYINT(1)` | NO | `1` if `qty_rcvd > qty_po` (0 rows). Default `0`. |
| `flag_damage_mismatch` | `TINYINT(1)` | NO | `1` if `qty_damage != total_items_damage` (0 rows). Default `0`. |
| `flag_negative_duration` | `TINYINT(1)` | NO | `1` if a core duration is negative (0 rows). Default `0`. |
| `is_multi_truck` | `TINYINT(1)` | NO | `1` if PO belongs to a multi-truck delivery (23 PO rows across 8 trips). Default `0`. |
| `flag_neg_lead_time` | `TINYINT(1)` | NO | `1` if `po_lead_time_days < 0` (26 rows). Default `0`. |
| `reason_delay` | `TEXT` | YES | Raw delay description (`1,784` `NULL`s). |
| `reason_late` | `TEXT` | YES | Raw reason for `sla_unloading_rcvd = 'LATE'` (240 non-null). |
| `reason_outstanding` | `TEXT` | YES | Raw reason for `sla_receiving = 'OUTSTANDING'` (224 non-null). |
| `remarks` | `TEXT` | YES | Free-text warehouse receiving remarks (`1,195` `NULL`s). |

---

## Standalone Audit Table

### `dq_summary_report` (10 rows)
Snapshot of Python-side DQ checks imported from `inbound_dq_summary_v2.csv`. No foreign keys.

| Column | Type | Null | Key | Description |
| :--- | :--- | :--- | :--- | :--- |
| `dq_id` | `INT` | NO | PK | Auto-increment row ID. |
| `check_name` | `VARCHAR(100)` | NO | | Name of validation rule. |
| `row_count` | `INT` | NO | | Rows triggering the rule. |
| `pct_of_rows` | `DECIMAL(6,2)` | NO | | Percentage of rows at that rule's grain (PO or Trip). |

---

## Analytical Views (`03_kpi_views_and_queries.sql`)

| View Name | Grain | Output Columns |
| :--- | :--- | :--- |
| `vw_kpi_monthly` | Month (`YYYY-MM`) | `ym`, `total_po`, `total_trip`, `po_per_trip`, `qty_po`, `qty_rcvd`, `fill_rate_pct`, `on_time_sched_pct`, `delay_trip_pct` |
| `vw_kpi_warehouse` | Warehouse | `origin_wh`, `total_po`, `total_trip`, `total_qty_po`, `fill_rate_pct`, `on_time_sched_pct`, `total_delay_trip`, `delay_trip_pct`, `avg_waiting_min`, `avg_unloading_min`, `sla_ul_pct`, `sla_rcv_pct`, `multi_truck_trips` |
| `vw_kpi_supplier_scorecard` | Supplier | `supplier`, `total_po`, `total_qty_po`, `total_qty_rcvd`, `fill_rate_pct`, `on_time_sched_pct`, `sla_ul_pct`, `sla_rcv_pct`, `total_qty_damage`, `gross_damage_rate_pct` |
| `vw_kpi_delay_reasons` | Delay category (delayed trips only) | `reason_delay_cat`, `trip_count`, `pct_of_delayed_trips`, `multi_reason_trips` |
| `vw_kpi_po_type` | PO type | `po_type`, `po_count`, `sla_ul_pct`, `sla_rcv_pct`, `med_grn_min`, `p90_grn_min` |
| `vw_dq_audit_live` | Audit check | `audit_check`, `row_count`, `pct_of_rows`, `grain` |
