USE inbound_db;

-- 1. View Tren Bulanan
CREATE OR REPLACE VIEW vw_kpi_monthly AS
WITH m_po AS (
  SELECT
    DATE_FORMAT(d.full_date, '%Y-%m') AS ym,
    COUNT(*) AS total_po,
    SUM(f.qty_po) AS qty_po,
    SUM(f.qty_rcvd) AS qty_rcvd,
    ROUND(AVG(CASE WHEN f.schedule_status = 'On Time' THEN 100.0 ELSE 0.0 END), 2) AS on_time_sched_pct
  FROM fact_inbound_po f
  JOIN dim_date d ON d.date_id = f.actual_inbound_date_id
  GROUP BY DATE_FORMAT(d.full_date, '%Y-%m')
),
m_trip AS (
  SELECT
    DATE_FORMAT(d.full_date, '%Y-%m') AS ym,
    COUNT(*) AS total_trip,
    SUM(CASE WHEN t.delay_truck_status = 'DELAY' THEN 1 ELSE 0 END) AS delay_trip
  FROM fact_inbound_trip t
  JOIN dim_date d ON d.date_id = t.inbound_date_id
  GROUP BY DATE_FORMAT(d.full_date, '%Y-%m')
)
SELECT
  p.ym, p.total_po, t.total_trip,
  ROUND(p.total_po * 1.0 / t.total_trip, 2) AS po_per_trip,
  p.qty_po, p.qty_rcvd,
  ROUND(p.qty_rcvd * 100.0 / NULLIF(p.qty_po, 0), 2) AS fill_rate_pct,
  p.on_time_sched_pct,
  ROUND(t.delay_trip * 100.0 / NULLIF(t.total_trip, 0), 2) AS delay_trip_pct
FROM m_po p
JOIN m_trip t ON t.ym = p.ym;

-- 2. View Perbandingan Warehouse
CREATE OR REPLACE VIEW vw_kpi_warehouse AS
WITH wp AS (
  SELECT
    w.origin_wh_code AS origin_wh,
    COUNT(*) AS total_po,
    SUM(f.qty_po) AS total_qty_po,
    SUM(f.qty_rcvd) AS total_qty_rcvd,
    ROUND(AVG(CASE WHEN f.schedule_status = 'On Time' THEN 100.0 ELSE 0.0 END), 2) AS on_time_sched_pct,
    ROUND(AVG(CASE WHEN f.sla_unloading_rcvd = 'ON TIME' THEN 100.0 ELSE 0.0 END), 2) AS sla_ul_pct,
    ROUND(AVG(CASE WHEN f.sla_receiving = 'ON TIME' THEN 100.0 ELSE 0.0 END), 2) AS sla_rcv_pct
  FROM fact_inbound_po f
  JOIN dim_warehouse w ON w.warehouse_id = f.warehouse_id
  GROUP BY w.origin_wh_code
),
wt AS (
  SELECT
    w.origin_wh_code AS origin_wh,
    COUNT(*) AS total_trip,
    SUM(CASE WHEN t.delay_truck_status = 'DELAY' THEN 1 ELSE 0 END) AS total_delay_trip,
    ROUND(AVG(CASE WHEN t.delay_truck_status = 'DELAY' THEN 100.0 ELSE 0.0 END), 2) AS delay_trip_pct,
    ROUND(AVG(t.waiting_time_min), 1) AS avg_waiting_min,
    ROUND(AVG(t.unloading_duration_min), 1) AS avg_unloading_min,
    SUM(t.is_multi_truck) AS multi_truck_trips
  FROM fact_inbound_trip t
  JOIN dim_warehouse w ON w.warehouse_id = t.warehouse_id
  GROUP BY w.origin_wh_code
)
SELECT
  wp.origin_wh, wp.total_po, wt.total_trip, wp.total_qty_po,
  ROUND(wp.total_qty_rcvd * 100.0 / NULLIF(wp.total_qty_po, 0), 2) AS fill_rate_pct,
  wp.on_time_sched_pct, wt.total_delay_trip, wt.delay_trip_pct,
  wt.avg_waiting_min, wt.avg_unloading_min,
  wp.sla_ul_pct, wp.sla_rcv_pct, wt.multi_truck_trips
FROM wp
JOIN wt ON wt.origin_wh = wp.origin_wh;

-- 3. View Scorecard Supplier
CREATE OR REPLACE VIEW vw_kpi_supplier_scorecard AS
SELECT
  s.supplier_name AS supplier,
  COUNT(*) AS total_po,
  SUM(f.qty_po) AS total_qty_po,
  SUM(f.qty_rcvd) AS total_qty_rcvd,
  ROUND(SUM(f.qty_rcvd) * 100.0 / NULLIF(SUM(f.qty_po), 0), 2) AS fill_rate_pct,
  ROUND(AVG(CASE WHEN f.schedule_status = 'On Time' THEN 100.0 ELSE 0.0 END), 2) AS on_time_sched_pct,
  ROUND(AVG(CASE WHEN f.sla_unloading_rcvd = 'ON TIME' THEN 100.0 ELSE 0.0 END), 2) AS sla_ul_pct,
  ROUND(AVG(CASE WHEN f.sla_receiving = 'ON TIME' THEN 100.0 ELSE 0.0 END), 2) AS sla_rcv_pct,
  SUM(f.qty_damage) AS total_qty_damage,
  ROUND(SUM(f.qty_damage) * 100.0 / NULLIF(SUM(f.good_rcv_qty + f.qty_damage), 0), 4) AS gross_damage_rate_pct
FROM fact_inbound_po f
JOIN dim_supplier s ON s.supplier_id = f.supplier_id
GROUP BY s.supplier_name;

-- 4. View Alasan Delay Truk (Level Trip Unik)
CREATE OR REPLACE VIEW vw_kpi_delay_reasons AS
SELECT
  dr.reason_delay_cat,
  COUNT(*) AS trip_count,
  ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 1) AS pct_of_delayed_trips,
  SUM(t.has_multi_delay_reason) AS multi_reason_trips
FROM fact_inbound_trip t
JOIN dim_delay_reason dr ON dr.delay_reason_id = t.delay_reason_id
WHERE t.delay_truck_status = 'DELAY'
GROUP BY dr.reason_delay_cat;

-- 5. View Scorecard Tipe PO (Median & P90 Bongkar->GRN)
CREATE OR REPLACE VIEW vw_kpi_po_type AS
WITH pt_rank AS (
  SELECT
    pt.po_type_name,
    f.unloading_vs_grn_min,
    f.sla_unloading_rcvd,
    f.sla_receiving,
    ROW_NUMBER() OVER (PARTITION BY pt.po_type_name ORDER BY f.unloading_vs_grn_min) AS rn,
    COUNT(*)     OVER (PARTITION BY pt.po_type_name) AS cnt
  FROM fact_inbound_po f
  JOIN dim_po_type pt ON pt.po_type_id = f.po_type_id
)
SELECT
  po_type_name AS po_type,
  MAX(cnt) AS po_count,
  ROUND(AVG(CASE WHEN sla_unloading_rcvd = 'ON TIME' THEN 100.0 ELSE 0.0 END), 2) AS sla_ul_pct,
  ROUND(AVG(CASE WHEN sla_receiving = 'ON TIME' THEN 100.0 ELSE 0.0 END), 2) AS sla_rcv_pct,
  ROUND(MAX(CASE WHEN rn = CEIL(0.50 * cnt) THEN unloading_vs_grn_min END), 2) AS med_grn_min,
  ROUND(MAX(CASE WHEN rn = CEIL(0.90 * cnt) THEN unloading_vs_grn_min END), 2) AS p90_grn_min
FROM pt_rank
GROUP BY po_type_name;

-- 6. View Audit Kualitas Data Langsung dari Tabel Fakta
CREATE OR REPLACE VIEW vw_dq_audit_live AS
SELECT 'Negatif PO lead time (< 0 hari)' AS audit_check,
       SUM(flag_neg_lead_time) AS row_count,
       ROUND(AVG(flag_neg_lead_time) * 100.0, 2) AS pct_of_rows,
       'PO' AS grain
FROM fact_inbound_po
UNION ALL
SELECT 'GRN sebelum selesai bongkar',
       SUM(CASE WHEN ts_grn_asn < ts_finished_unloading THEN 1 ELSE 0 END),
       ROUND(AVG(CASE WHEN ts_grn_asn < ts_finished_unloading THEN 100.0 ELSE 0.0 END), 2),
       'PO'
FROM fact_inbound_po
UNION ALL
SELECT 'ASN close sebelum truk tiba',
       SUM(CASE WHEN ts_asn_close < ts_truck_arrived THEN 1 ELSE 0 END),
       ROUND(AVG(CASE WHEN ts_asn_close < ts_truck_arrived THEN 100.0 ELSE 0.0 END), 2),
       'PO'
FROM fact_inbound_po
UNION ALL
SELECT 'Durasi bongkar > 24 jam (1440 mnt)',
       SUM(CASE WHEN unloading_duration_min > 1440 THEN 1 ELSE 0 END),
       ROUND(AVG(CASE WHEN unloading_duration_min > 1440 THEN 100.0 ELSE 0.0 END), 2),
       'PO'
FROM fact_inbound_po
UNION ALL
SELECT 'Durasi bongkar > 24 jam (1440 mnt)',
       SUM(CASE WHEN unloading_duration_min > 1440 THEN 1 ELSE 0 END),
       ROUND(AVG(CASE WHEN unloading_duration_min > 1440 THEN 100.0 ELSE 0.0 END), 2),
       'Trip'
FROM fact_inbound_trip
UNION ALL
SELECT 'Raw damage_rate_pct > 100% (anomali rumus)',
       SUM(CASE WHEN raw_damage_rate_pct > 100 THEN 1 ELSE 0 END),
       ROUND(AVG(CASE WHEN raw_damage_rate_pct > 100 THEN 100.0 ELSE 0.0 END), 2),
       'PO'
FROM fact_inbound_po
UNION ALL
SELECT 'Qty mismatch (PO != good + damage + didnt_come)',
       SUM(flag_qty_mismatch),
       ROUND(AVG(flag_qty_mismatch) * 100.0, 2),
       'PO'
FROM fact_inbound_po;

-- =========================================================
-- EKSEKUSI LAPORAN KPI (Q1 - Q8)
-- =========================================================
SELECT '=== Q1: Rekonsiliasi Tabel Fakta PO vs Trip ===' AS bagian;
SELECT
  COUNT(*) AS po_rows,
  (SELECT COUNT(*) FROM fact_inbound_trip) AS trip_rows,
  SUM(qty_po) AS sum_po_qty,
  (SELECT SUM(total_qty_po) FROM fact_inbound_trip) AS sum_trip_qty_po,
  SUM(qty_rcvd) AS sum_po_rcvd,
  (SELECT SUM(total_qty_rcvd) FROM fact_inbound_trip) AS sum_trip_rcvd,
  SUM(qty_damage) AS sum_po_dmg,
  (SELECT SUM(total_qty_damage) FROM fact_inbound_trip) AS sum_trip_dmg,
  ROUND(SUM(qty_rcvd) * 100.0 / NULLIF(SUM(qty_po), 0), 2) AS overall_fill_rate_pct,
  ROUND(SUM(qty_damage) * 100.0 / NULLIF(SUM(good_rcv_qty + qty_damage), 0), 4) AS overall_gross_dmg_pct
FROM fact_inbound_po;

SELECT '=== Q2: Tren Bulanan ===' AS bagian;
SELECT * FROM vw_kpi_monthly ORDER BY ym;

SELECT '=== Q3: Perbandingan Warehouse ===' AS bagian;
SELECT * FROM vw_kpi_warehouse ORDER BY origin_wh;

SELECT '=== Q4: Alasan Delay Truk (Trip Unik) ===' AS bagian;
SELECT * FROM vw_kpi_delay_reasons ORDER BY trip_count DESC;

SELECT '=== Q5: Bottleneck Durasi per Tahap (Median & P90) ===' AS bagian;
WITH stage_vals AS (
  SELECT '1_Waiting (Trip)' AS tahap, waiting_time_min AS val FROM fact_inbound_trip
  UNION ALL
  SELECT '2_Unloading (Trip)', unloading_duration_min FROM fact_inbound_trip
  UNION ALL
  SELECT '3_Rcvd->Putaway (PO)', rcvd_to_putaway_min FROM fact_inbound_po
  UNION ALL
  SELECT '4_Bongkar->GRN (PO)', unloading_vs_grn_min FROM fact_inbound_po
),
ranked AS (
  SELECT
    tahap, val,
    ROW_NUMBER() OVER (PARTITION BY tahap ORDER BY val) AS rn,
    COUNT(*)     OVER (PARTITION BY tahap)              AS cnt
  FROM stage_vals
)
SELECT
  tahap,
  MAX(cnt) AS n_rows,
  ROUND(MAX(CASE WHEN rn = CEIL(0.50 * cnt) THEN val END), 2) AS median_min,
  ROUND(MAX(CASE WHEN rn = CEIL(0.90 * cnt) THEN val END), 2) AS p90_min
FROM ranked
GROUP BY tahap
ORDER BY tahap;

SELECT '=== Q6: Scorecard Tipe PO ===' AS bagian;
SELECT * FROM vw_kpi_po_type ORDER BY po_count DESC;

SELECT '=== Q7: Top 10 Supplier berdasar Jumlah PO ===' AS bagian;
SELECT * FROM vw_kpi_supplier_scorecard ORDER BY total_po DESC LIMIT 10;

SELECT '=== Q8: Audit Kualitas Data (Live Fact Tables) ===' AS bagian;
SELECT * FROM vw_dq_audit_live;
