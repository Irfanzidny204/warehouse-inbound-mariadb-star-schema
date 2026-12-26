USE inbound_db;

SET FOREIGN_KEY_CHECKS = 0;
DROP TABLE IF EXISTS fact_inbound_po;
DROP TABLE IF EXISTS fact_inbound_trip;
DROP TABLE IF EXISTS dq_summary_report;
DROP TABLE IF EXISTS dim_delay_reason;
DROP TABLE IF EXISTS dim_truck_type;
DROP TABLE IF EXISTS dim_po_type;
DROP TABLE IF EXISTS dim_category;
DROP TABLE IF EXISTS dim_brand;
DROP TABLE IF EXISTS dim_supplier;
DROP TABLE IF EXISTS dim_warehouse;
DROP TABLE IF EXISTS dim_date;
SET FOREIGN_KEY_CHECKS = 1;

-- =========================================================
-- 1. TABEL DIMENSI
-- =========================================================
CREATE TABLE dim_date (
  date_id      INT         NOT NULL,
  full_date    DATE        NOT NULL,
  year_num     SMALLINT    NOT NULL,
  quarter_num  TINYINT     NOT NULL,
  month_num    TINYINT     NOT NULL,
  month_name   VARCHAR(10) NOT NULL,
  day_num      TINYINT     NOT NULL,
  day_of_week  TINYINT     NOT NULL,
  day_name     VARCHAR(15) NOT NULL,
  is_weekend   TINYINT(1)  NOT NULL,
  PRIMARY KEY (date_id),
  UNIQUE KEY uq_dim_date_full (full_date)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE dim_warehouse (
  warehouse_id    INT         NOT NULL AUTO_INCREMENT,
  origin_wh_code  VARCHAR(20) NOT NULL,
  PRIMARY KEY (warehouse_id),
  UNIQUE KEY uq_dim_wh_code (origin_wh_code)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE dim_supplier (
  supplier_id    INT         NOT NULL AUTO_INCREMENT,
  supplier_name  VARCHAR(50) NOT NULL,
  PRIMARY KEY (supplier_id),
  UNIQUE KEY uq_dim_supplier_name (supplier_name)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE dim_brand (
  brand_id    INT         NOT NULL AUTO_INCREMENT,
  brand_name  VARCHAR(30) NOT NULL,
  PRIMARY KEY (brand_id),
  UNIQUE KEY uq_dim_brand_name (brand_name)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE dim_category (
  category_id    INT         NOT NULL AUTO_INCREMENT,
  category_name  VARCHAR(30) NOT NULL,
  PRIMARY KEY (category_id),
  UNIQUE KEY uq_dim_category_name (category_name)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE dim_po_type (
  po_type_id    INT         NOT NULL AUTO_INCREMENT,
  po_type_name  VARCHAR(25) NOT NULL,
  PRIMARY KEY (po_type_id),
  UNIQUE KEY uq_dim_po_type_name (po_type_name)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE dim_truck_type (
  truck_type_id    INT         NOT NULL AUTO_INCREMENT,
  truck_type_name  VARCHAR(50) NOT NULL,
  PRIMARY KEY (truck_type_id),
  UNIQUE KEY uq_dim_truck_type_name (truck_type_name)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE dim_delay_reason (
  delay_reason_id   INT         NOT NULL AUTO_INCREMENT,
  reason_delay_cat  VARCHAR(50) NOT NULL,
  PRIMARY KEY (delay_reason_id),
  UNIQUE KEY uq_dim_delay_reason (reason_delay_cat)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- =========================================================
-- 2. TABEL FAKTA & AUDIT DQ
-- =========================================================
CREATE TABLE fact_inbound_trip (
  trip_id                 VARCHAR(20)   NOT NULL,
  inbound_date_id         INT           NOT NULL,
  warehouse_id            INT           NOT NULL,
  supplier_id             INT           NOT NULL,
  truck_type_id           INT           NOT NULL,
  delay_reason_id         INT           NULL,
  fleet_id                VARCHAR(20)   NOT NULL,
  ts_truck_arrived        DATETIME      NOT NULL,
  ts_start_unloading      DATETIME      NOT NULL,
  ts_finished_unloading   DATETIME      NOT NULL,
  waiting_time_min        DECIMAL(12,4) NOT NULL,
  unloading_duration_min  DECIMAL(12,4) NOT NULL,
  delay_truck_status      VARCHAR(20)   NOT NULL,
  po_count                INT           NOT NULL,
  total_qty_po            INT           NOT NULL,
  total_qty_rcvd          INT           NOT NULL,
  total_qty_damage        INT           NOT NULL,
  has_multi_delay_reason  TINYINT(1)    NOT NULL DEFAULT 0,
  is_multi_truck          TINYINT(1)    NOT NULL DEFAULT 0,
  PRIMARY KEY (trip_id),
  INDEX idx_ftrip_date (inbound_date_id),
  INDEX idx_ftrip_wh (warehouse_id),
  INDEX idx_ftrip_supplier (supplier_id),
  INDEX idx_ftrip_delay (delay_truck_status, delay_reason_id),
  CONSTRAINT fk_ftrip_date      FOREIGN KEY (inbound_date_id) REFERENCES dim_date (date_id),
  CONSTRAINT fk_ftrip_wh        FOREIGN KEY (warehouse_id)    REFERENCES dim_warehouse (warehouse_id),
  CONSTRAINT fk_ftrip_supplier  FOREIGN KEY (supplier_id)     REFERENCES dim_supplier (supplier_id),
  CONSTRAINT fk_ftrip_truck     FOREIGN KEY (truck_type_id)   REFERENCES dim_truck_type (truck_type_id),
  CONSTRAINT fk_ftrip_delay_rsn FOREIGN KEY (delay_reason_id) REFERENCES dim_delay_reason (delay_reason_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE fact_inbound_po (
  po_number               VARCHAR(20)   NOT NULL,
  asn_no                  VARCHAR(20)   NOT NULL,
  trip_id                 VARCHAR(20)   NOT NULL,
  po_release_date_id      INT           NOT NULL,
  plan_schedule_date_id   INT           NOT NULL,
  actual_inbound_date_id  INT           NOT NULL,
  warehouse_id            INT           NOT NULL,
  supplier_id             INT           NOT NULL,
  brand_id                INT           NOT NULL,
  category_id             INT           NOT NULL,
  po_type_id              INT           NOT NULL,
  truck_type_id           INT           NOT NULL,
  delay_reason_id         INT           NULL,
  fleet_id                VARCHAR(20)   NOT NULL,
  asn_status              VARCHAR(20)   NOT NULL,
  qty_po                  INT           NOT NULL,
  good_rcv_qty            INT           NOT NULL,
  qty_damage              INT           NOT NULL,
  qty_rcvd                INT           NOT NULL,
  total_items_grn         INT           NOT NULL,
  total_items_damage      INT           NOT NULL,
  total_items_return      INT           NOT NULL,
  items_didnt_come        INT           NOT NULL,
  reject_not_in_po        INT           NOT NULL,
  qty_accounted           INT           NOT NULL,
  qty_recon_diff          INT           NOT NULL,
  ts_truck_arrived        DATETIME      NOT NULL,
  ts_start_unloading      DATETIME      NOT NULL,
  ts_finished_unloading   DATETIME      NOT NULL,
  ts_grn_asn              DATETIME      NOT NULL,
  ts_start_received       DATETIME      NOT NULL,
  ts_start_putaway        DATETIME      NOT NULL,
  ts_asn_close            DATETIME      NOT NULL,
  waiting_time_min        DECIMAL(12,4) NOT NULL,
  unloading_duration_min  DECIMAL(12,4) NOT NULL,
  rcvd_to_putaway_min     DECIMAL(12,4) NOT NULL,
  unloading_vs_grn_min    DECIMAL(12,4) NOT NULL,
  schedule_diff_days      INT           NOT NULL,
  schedule_status         VARCHAR(20)   NOT NULL,
  accuracy_schedule_bool  TINYINT(1)    NOT NULL,
  po_lead_time_days       INT           NOT NULL,
  delay_truck_status      VARCHAR(20)   NOT NULL,
  sla_unloading_rcvd      VARCHAR(20)   NOT NULL,
  sla_receiving           VARCHAR(20)   NOT NULL,
  fill_rate_pct           DECIMAL(7,4)  NOT NULL,
  gross_damage_rate_pct   DECIMAL(10,4) NULL,
  raw_damage_rate_pct     DECIMAL(10,4) NULL,
  flag_qty_mismatch       TINYINT(1)    NOT NULL DEFAULT 0,
  flag_over_delivery      TINYINT(1)    NOT NULL DEFAULT 0,
  flag_damage_mismatch    TINYINT(1)    NOT NULL DEFAULT 0,
  flag_negative_duration  TINYINT(1)    NOT NULL DEFAULT 0,
  is_multi_truck          TINYINT(1)    NOT NULL DEFAULT 0,
  flag_neg_lead_time      TINYINT(1)    NOT NULL DEFAULT 0,
  reason_delay            TEXT          NULL,
  reason_late             TEXT          NULL,
  reason_outstanding      TEXT          NULL,
  remarks                 TEXT          NULL,
  PRIMARY KEY (po_number),
  UNIQUE KEY uq_fpo_asn (asn_no),
  INDEX idx_fpo_trip (trip_id),
  INDEX idx_fpo_actual_date (actual_inbound_date_id),
  INDEX idx_fpo_wh (warehouse_id),
  INDEX idx_fpo_supplier (supplier_id),
  INDEX idx_fpo_po_type (po_type_id),
  CONSTRAINT fk_fpo_trip       FOREIGN KEY (trip_id)                REFERENCES fact_inbound_trip (trip_id),
  CONSTRAINT fk_fpo_rel_date   FOREIGN KEY (po_release_date_id)     REFERENCES dim_date (date_id),
  CONSTRAINT fk_fpo_plan_date  FOREIGN KEY (plan_schedule_date_id)  REFERENCES dim_date (date_id),
  CONSTRAINT fk_fpo_act_date   FOREIGN KEY (actual_inbound_date_id) REFERENCES dim_date (date_id),
  CONSTRAINT fk_fpo_wh         FOREIGN KEY (warehouse_id)           REFERENCES dim_warehouse (warehouse_id),
  CONSTRAINT fk_fpo_supplier   FOREIGN KEY (supplier_id)            REFERENCES dim_supplier (supplier_id),
  CONSTRAINT fk_fpo_brand      FOREIGN KEY (brand_id)               REFERENCES dim_brand (brand_id),
  CONSTRAINT fk_fpo_category   FOREIGN KEY (category_id)            REFERENCES dim_category (category_id),
  CONSTRAINT fk_fpo_po_type    FOREIGN KEY (po_type_id)             REFERENCES dim_po_type (po_type_id),
  CONSTRAINT fk_fpo_truck      FOREIGN KEY (truck_type_id)          REFERENCES dim_truck_type (truck_type_id),
  CONSTRAINT fk_fpo_delay_rsn  FOREIGN KEY (delay_reason_id)        REFERENCES dim_delay_reason (delay_reason_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

CREATE TABLE dq_summary_report (
  dq_id        INT          NOT NULL AUTO_INCREMENT,
  check_name   VARCHAR(100) NOT NULL,
  row_count    INT          NOT NULL,
  pct_of_rows  DECIMAL(6,2) NOT NULL,
  PRIMARY KEY (dq_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci;

-- =========================================================
-- 3. POPULATE DIMENSI (ETL: stg_* -> dim_*)
-- =========================================================
-- Rentang kalender kontinu mencakup po_date_release paling awal (2025-11-09) s.d. akhir 2026
INSERT INTO dim_date (date_id, full_date, year_num, quarter_num, month_num, month_name, day_num, day_of_week, day_name, is_weekend)
WITH RECURSIVE cal AS (
  SELECT DATE('2025-11-01') AS d
  UNION ALL
  SELECT DATE_ADD(d, INTERVAL 1 DAY)
  FROM cal
  WHERE d < '2026-12-31'
)
SELECT
  CAST(DATE_FORMAT(d, '%Y%m%d') AS UNSIGNED),
  d,
  YEAR(d),
  QUARTER(d),
  MONTH(d),
  DATE_FORMAT(d, '%b'),
  DAY(d),
  DAYOFWEEK(d),
  DATE_FORMAT(d, '%W'),
  CASE WHEN DAYOFWEEK(d) IN (1, 7) THEN 1 ELSE 0 END
FROM cal;

INSERT INTO dim_warehouse (origin_wh_code)
SELECT DISTINCT origin_wh FROM stg_inbound_po ORDER BY origin_wh;

INSERT INTO dim_supplier (supplier_name)
SELECT DISTINCT supplier FROM stg_inbound_po ORDER BY supplier;

INSERT INTO dim_brand (brand_name)
SELECT DISTINCT brand FROM stg_inbound_po ORDER BY brand;

INSERT INTO dim_category (category_name)
SELECT DISTINCT category FROM stg_inbound_po ORDER BY category;

INSERT INTO dim_po_type (po_type_name)
SELECT DISTINCT po_type FROM stg_inbound_po ORDER BY po_type;

INSERT INTO dim_truck_type (truck_type_name)
SELECT DISTINCT truck_type FROM stg_inbound_po ORDER BY truck_type;

INSERT INTO dim_delay_reason (reason_delay_cat)
SELECT DISTINCT reason_delay_cat
FROM stg_inbound_po
WHERE reason_delay_cat IS NOT NULL
ORDER BY reason_delay_cat;

-- =========================================================
-- 4. POPULATE TABEL FAKTA & DQ REPORT
-- =========================================================
INSERT INTO fact_inbound_trip (
  trip_id, inbound_date_id, warehouse_id, supplier_id, truck_type_id,
  delay_reason_id, fleet_id, ts_truck_arrived, ts_start_unloading,
  ts_finished_unloading, waiting_time_min, unloading_duration_min,
  delay_truck_status, po_count, total_qty_po, total_qty_rcvd,
  total_qty_damage, has_multi_delay_reason, is_multi_truck
)
SELECT
  t.trip_id, d.date_id, w.warehouse_id, s.supplier_id, tt.truck_type_id,
  dr.delay_reason_id, t.fleet_id, t.ts_truck_arrived, t.ts_start_unloading,
  t.ts_finished_unloading, t.waiting_time_min, t.unloading_duration_min,
  t.delay_truck_status, t.po_count, t.total_qty_po, t.total_qty_rcvd,
  t.total_qty_damage, t.has_multi_delay_reason, t.is_multi_truck
FROM stg_inbound_trip t
JOIN dim_date         d  ON d.full_date         = t.actual_inbound_date
JOIN dim_warehouse    w  ON w.origin_wh_code    = t.origin_wh
JOIN dim_supplier     s  ON s.supplier_name     = t.supplier
JOIN dim_truck_type   tt ON tt.truck_type_name  = t.truck_type
LEFT JOIN dim_delay_reason dr ON dr.reason_delay_cat = t.reason_delay_cat;

INSERT INTO fact_inbound_po (
  po_number, asn_no, trip_id,
  po_release_date_id, plan_schedule_date_id, actual_inbound_date_id,
  warehouse_id, supplier_id, brand_id, category_id, po_type_id, truck_type_id, delay_reason_id,
  fleet_id, asn_status,
  qty_po, good_rcv_qty, qty_damage, qty_rcvd,
  total_items_grn, total_items_damage, total_items_return, items_didnt_come, reject_not_in_po,
  qty_accounted, qty_recon_diff,
  ts_truck_arrived, ts_start_unloading, ts_finished_unloading, ts_grn_asn,
  ts_start_received, ts_start_putaway, ts_asn_close,
  waiting_time_min, unloading_duration_min, rcvd_to_putaway_min, unloading_vs_grn_min,
  schedule_diff_days, schedule_status, accuracy_schedule_bool, po_lead_time_days,
  delay_truck_status, sla_unloading_rcvd, sla_receiving,
  fill_rate_pct, gross_damage_rate_pct, raw_damage_rate_pct,
  flag_qty_mismatch, flag_over_delivery, flag_damage_mismatch, flag_negative_duration,
  is_multi_truck, flag_neg_lead_time,
  reason_delay, reason_late, reason_outstanding, remarks
)
SELECT
  p.po_number, p.asn_no, p.trip_id,
  CAST(DATE_FORMAT(p.po_date_release, '%Y%m%d') AS UNSIGNED),
  CAST(DATE_FORMAT(p.plan_schedule_date, '%Y%m%d') AS UNSIGNED),
  CAST(DATE_FORMAT(p.actual_inbound_date, '%Y%m%d') AS UNSIGNED),
  w.warehouse_id, s.supplier_id, b.brand_id, c.category_id, pt.po_type_id, tt.truck_type_id, dr.delay_reason_id,
  p.fleet_id, p.asn_status,
  p.qty_po, p.good_rcv_qty, p.qty_damage, p.qty_rcvd,
  p.total_items_grn, p.total_items_damage, p.total_items_return, p.items_didnt_come, p.reject_not_in_po,
  p.qty_accounted, p.qty_recon_diff,
  p.ts_truck_arrived, p.ts_start_unloading, p.ts_finished_unloading, p.ts_grn_asn,
  p.ts_start_received, p.ts_start_putaway, p.ts_asn_close,
  p.waiting_time_min, p.unloading_duration_min, p.rcvd_to_putaway_min, p.unloading_vs_grn_min,
  p.schedule_diff_days, p.schedule_status, p.accuracy_schedule_bool, p.po_lead_time_days,
  p.delay_truck_status, p.sla_unloading_rcvd, p.sla_receiving,
  p.fill_rate_pct,
  ROUND(p.qty_damage * 100.0 / NULLIF(p.good_rcv_qty + p.qty_damage, 0), 4),
  ROUND(p.damage_rate_pct, 4),
  p.flag_qty_mismatch, p.flag_over_delivery, p.flag_damage_mismatch, p.flag_negative_duration,
  p.is_multi_truck, p.flag_neg_lead_time,
  p.reason_delay, p.reason_late, p.reason_outstanding, p.remarks
FROM stg_inbound_po p
JOIN dim_warehouse    w  ON w.origin_wh_code   = p.origin_wh
JOIN dim_supplier     s  ON s.supplier_name    = p.supplier
JOIN dim_brand        b  ON b.brand_name       = p.brand
JOIN dim_category     c  ON c.category_name    = p.category
JOIN dim_po_type      pt ON pt.po_type_name    = p.po_type
JOIN dim_truck_type   tt ON tt.truck_type_name = p.truck_type
LEFT JOIN dim_delay_reason dr ON dr.reason_delay_cat = p.reason_delay_cat;

INSERT INTO dq_summary_report (check_name, row_count, pct_of_rows)
SELECT check_name, row_count, pct_of_rows FROM stg_dq_summary;
