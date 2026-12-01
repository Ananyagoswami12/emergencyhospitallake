-- Emergency & Hospital Resource Intelligence: analytical queries and Power BI views
-- Demo analytical assumption: triage levels 1 and 2 are "high acuity". This is a configurable
-- reporting grouping only, not a universal clinical standard or a treatment rule.

\set ON_ERROR_STOP on

CREATE OR REPLACE VIEW vw_dashboard_ed_visits AS
SELECT
    f.visit_id, f.patient_key, f.arrival_ts, f.triage_ts, f.provider_start_ts, f.departure_ts,
    f.triage_level, f.disposition, f.arrival_to_triage_minutes, f.triage_to_provider_minutes,
    f.ed_length_of_stay_minutes,
    d.full_date AS arrival_date, d.calendar_year, d.calendar_month, d.month_name, d.day_name, d.iso_day_of_week, d.is_weekend,
    extract(hour FROM f.arrival_ts)::integer AS arrival_hour,
    dept.department_id, dept.department_name, dept.department_type,
    p.age_band,
    (f.triage_level <= 2) AS is_high_acuity
FROM fact_ed_visit f
JOIN dim_date d ON d.date_key = f.arrival_date_key
JOIN dim_department dept ON dept.department_key = f.department_key
JOIN dim_patient p ON p.patient_key = f.patient_key;

CREATE OR REPLACE VIEW vw_dashboard_bed_history AS
SELECT
    b.snapshot_ts, d.full_date AS snapshot_date, dept.department_id, dept.department_name, dept.department_type,
    b.occupied_beds, b.available_beds, b.staffed_beds, b.occupancy_pct
FROM fact_bed_snapshot b
JOIN dim_date d ON d.date_key = b.snapshot_date_key
JOIN dim_department dept ON dept.department_key = b.department_key;

CREATE OR REPLACE VIEW vw_dashboard_latest_beds AS
SELECT snapshot_ts, snapshot_date, department_id, department_name, department_type,
       occupied_beds, available_beds, staffed_beds, occupancy_pct
FROM (
    SELECT h.*, row_number() OVER (PARTITION BY department_id ORDER BY snapshot_ts DESC) AS rn
    FROM vw_dashboard_bed_history h
) ranked
WHERE rn = 1;

CREATE OR REPLACE VIEW vw_dashboard_overview AS
SELECT
    (SELECT count(*) FROM fact_ed_visit) AS total_emergency_visits,
    (SELECT round(avg(arrival_to_triage_minutes), 2) FROM fact_ed_visit) AS avg_arrival_to_triage_minutes,
    (SELECT round(avg(triage_to_provider_minutes), 2) FROM fact_ed_visit) AS avg_triage_to_provider_minutes,
    (SELECT round(100.0 * avg((triage_level <= 2)::integer), 2) FROM fact_ed_visit) AS high_acuity_visit_pct,
    (SELECT round(100.0 * sum(occupied_beds) / nullif(sum(staffed_beds), 0), 2) FROM vw_dashboard_latest_beds) AS latest_bed_occupancy_pct,
    (SELECT sum(available_beds) FROM vw_dashboard_latest_beds) AS latest_available_beds;

-- Reconciliation: sources are intentionally messy, so fact counts need not equal source counts.
SELECT 'stg_visits' AS object_name, count(*) AS row_count FROM stg_visits
UNION ALL SELECT 'stg_triage', count(*) FROM stg_triage
UNION ALL SELECT 'stg_bed_status', count(*) FROM stg_bed_status
UNION ALL SELECT 'fact_ed_visit', count(*) FROM fact_ed_visit
UNION ALL SELECT 'fact_bed_snapshot', count(*) FROM fact_bed_snapshot
UNION ALL SELECT 'latest_successful_run_rejects', count(*)
FROM etl_rejects
WHERE run_id = (SELECT run_id FROM etl_runs WHERE status = 'SUCCESS' ORDER BY completed_at DESC LIMIT 1)
ORDER BY object_name;

-- Data-quality summary for the latest completed ETL run.
SELECT source_dataset, rejection_reason, count(*) AS rejected_rows
FROM etl_rejects
WHERE run_id = (SELECT run_id FROM etl_runs WHERE status = 'SUCCESS' ORDER BY completed_at DESC LIMIT 1)
GROUP BY source_dataset, rejection_reason
ORDER BY source_dataset, rejection_reason;

-- Q1. Patient inflow: daily volume, hourly arrivals, and peak days.
SELECT arrival_date, count(*) AS emergency_visits
FROM vw_dashboard_ed_visits
GROUP BY arrival_date
ORDER BY arrival_date;

SELECT arrival_hour, count(*) AS emergency_visits
FROM vw_dashboard_ed_visits
GROUP BY arrival_hour
ORDER BY emergency_visits DESC, arrival_hour;

SELECT arrival_date, day_name, count(*) AS emergency_visits
FROM vw_dashboard_ed_visits
GROUP BY arrival_date, day_name
ORDER BY emergency_visits DESC, arrival_date
LIMIT 10;

-- Q2. Waiting times. Arrival-to-triage, triage-to-provider, and total ED length of stay are separate measures.
SELECT
    round(avg(arrival_to_triage_minutes), 2) AS avg_arrival_to_triage_minutes,
    round(percentile_cont(0.5) WITHIN GROUP (ORDER BY arrival_to_triage_minutes)::numeric, 2) AS median_arrival_to_triage_minutes,
    round(percentile_cont(0.9) WITHIN GROUP (ORDER BY arrival_to_triage_minutes)::numeric, 2) AS p90_arrival_to_triage_minutes,
    round(avg(triage_to_provider_minutes), 2) AS avg_triage_to_provider_minutes,
    round(avg(ed_length_of_stay_minutes) FILTER (WHERE ed_length_of_stay_minutes IS NOT NULL), 2) AS avg_ed_length_of_stay_minutes
FROM fact_ed_visit;

SELECT department_name,
       count(*) AS visits,
       round(avg(arrival_to_triage_minutes), 2) AS avg_arrival_to_triage_minutes,
       round(percentile_cont(0.5) WITHIN GROUP (ORDER BY arrival_to_triage_minutes)::numeric, 2) AS median_arrival_to_triage_minutes,
       round(percentile_cont(0.9) WITHIN GROUP (ORDER BY arrival_to_triage_minutes)::numeric, 2) AS p90_arrival_to_triage_minutes,
       round(avg(triage_to_provider_minutes), 2) AS avg_triage_to_provider_minutes
FROM vw_dashboard_ed_visits
GROUP BY department_name
ORDER BY avg_arrival_to_triage_minutes DESC, department_name;

-- Q3. Triage analysis. "High acuity" means configured levels 1-2 for this demo.
SELECT triage_level, count(*) AS visits,
       round(100.0 * count(*) / sum(count(*)) OVER (), 2) AS visit_pct
FROM fact_ed_visit
GROUP BY triage_level
ORDER BY triage_level;

SELECT round(100.0 * avg((triage_level <= 2)::integer), 2) AS high_acuity_visit_pct
FROM fact_ed_visit;

SELECT arrival_date, department_name, triage_level, count(*) AS visits
FROM vw_dashboard_ed_visits
GROUP BY arrival_date, department_name, triage_level
ORDER BY arrival_date, department_name, triage_level;

-- Q4. Department workload: volume by department, hour, and day.
SELECT department_name, department_type, count(*) AS emergency_visits
FROM vw_dashboard_ed_visits
GROUP BY department_name, department_type
ORDER BY emergency_visits DESC, department_name;

SELECT department_name, arrival_hour, count(*) AS emergency_visits
FROM vw_dashboard_ed_visits
GROUP BY department_name, arrival_hour
ORDER BY department_name, arrival_hour;

SELECT arrival_date, department_name, count(*) AS emergency_visits
FROM vw_dashboard_ed_visits
GROUP BY arrival_date, department_name
ORDER BY arrival_date, department_name;

-- Q5. Bed utilisation. Current capacity comes from exactly the latest snapshot per department;
-- do not sum all historical snapshots to represent current availability.
SELECT department_name, department_type, snapshot_ts, occupied_beds, available_beds, staffed_beds, occupancy_pct
FROM vw_dashboard_latest_beds
ORDER BY occupancy_pct DESC, department_name;

SELECT sum(available_beds) AS latest_available_beds,
       round(100.0 * sum(occupied_beds) / nullif(sum(staffed_beds), 0), 2) AS latest_network_occupancy_pct
FROM vw_dashboard_latest_beds;

SELECT snapshot_ts, department_name, occupied_beds, available_beds, staffed_beds, occupancy_pct
FROM vw_dashboard_bed_history
ORDER BY snapshot_ts, department_name;

-- Q6. Descriptive operational signals. These highlight coincident pressure indicators, not causation.
WITH daily_arrivals AS (
    SELECT arrival_date, count(*) AS visits
    FROM vw_dashboard_ed_visits
    GROUP BY arrival_date
), daily_beds AS (
    SELECT snapshot_date, round(avg(occupancy_pct), 2) AS avg_department_occupancy_pct
    FROM vw_dashboard_bed_history
    GROUP BY snapshot_date
), arrival_threshold AS (
    SELECT percentile_cont(0.8) WITHIN GROUP (ORDER BY visits) AS p80_visits
    FROM daily_arrivals
)
SELECT a.arrival_date, a.visits, b.avg_department_occupancy_pct,
       CASE WHEN a.visits >= t.p80_visits THEN 'HIGH ARRIVAL VOLUME' ELSE 'Typical arrival volume' END AS arrival_signal,
       CASE WHEN b.avg_department_occupancy_pct >= 85 THEN 'HIGH BED UTILISATION' ELSE 'Below 85% utilisation' END AS bed_signal
FROM daily_arrivals a
LEFT JOIN daily_beds b ON b.snapshot_date = a.arrival_date
 CROSS JOIN arrival_threshold t
ORDER BY a.arrival_date;

-- The compact one-row view is the source for overview KPI cards in Power BI.
SELECT * FROM vw_dashboard_overview;
