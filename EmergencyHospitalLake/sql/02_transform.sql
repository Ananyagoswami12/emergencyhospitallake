-- Emergency & Hospital Resource Intelligence: rerunnable SQL ETL
-- Rule summary: invalid records are retained in staging and written to etl_rejects;
-- warehouse facts are rebuilt atomically from the current staging snapshot.

\set ON_ERROR_STOP on
BEGIN;

CREATE TEMP TABLE _run_context (run_id uuid PRIMARY KEY) ON COMMIT DROP;
INSERT INTO _run_context SELECT gen_random_uuid();
INSERT INTO etl_runs (run_id, notes)
SELECT run_id, 'Warehouse rebuilt from current staging snapshot' FROM _run_context;

-- 1) Departments: trim, standardise and keep one valid source row per business key.
CREATE TEMP TABLE _department_norm ON COMMIT DROP AS
SELECT
    ctid::text AS source_pointer,
    upper(NULLIF(btrim(department_id), '')) AS department_id,
    initcap(lower(NULLIF(btrim(department_name), ''))) AS department_name,
    upper(NULLIF(btrim(department_type), '')) AS department_type,
    row_number() OVER (PARTITION BY upper(NULLIF(btrim(department_id), '')) ORDER BY ctid) AS department_rn,
    jsonb_build_object('department_id', department_id, 'department_name', department_name, 'department_type', department_type) AS raw_record
FROM stg_departments;

INSERT INTO etl_rejects (run_id, source_dataset, source_record_identifier, rejection_reason, raw_record)
SELECT c.run_id, 'departments', n.source_pointer,
       concat_ws('; ',
           CASE WHEN n.department_id IS NULL THEN 'Missing department_id' END,
           CASE WHEN n.department_name IS NULL THEN 'Missing department_name' END,
           CASE WHEN n.department_type IS NULL THEN 'Missing department_type' END,
           CASE WHEN n.department_rn > 1 THEN 'Duplicate department_id after standardisation' END),
       n.raw_record
FROM _department_norm n CROSS JOIN _run_context c
WHERE n.department_id IS NULL OR n.department_name IS NULL OR n.department_type IS NULL OR n.department_rn > 1;

CREATE TEMP TABLE _valid_departments ON COMMIT DROP AS
SELECT department_id, department_name, department_type
FROM _department_norm
WHERE department_id IS NOT NULL AND department_name IS NOT NULL AND department_type IS NOT NULL AND department_rn = 1;

-- 2) Patients: only synthetic age bands are accepted. Patient identifiers contain no PII.
CREATE TEMP TABLE _patient_norm ON COMMIT DROP AS
SELECT
    ctid::text AS source_pointer,
    upper(NULLIF(btrim(patient_key), '')) AS patient_key,
    NULLIF(btrim(age_band), '') AS age_band,
    row_number() OVER (PARTITION BY upper(NULLIF(btrim(patient_key), '')) ORDER BY ctid) AS patient_rn,
    jsonb_build_object('patient_key', patient_key, 'age_band', age_band) AS raw_record
FROM stg_patients;

INSERT INTO etl_rejects (run_id, source_dataset, source_record_identifier, rejection_reason, raw_record)
SELECT c.run_id, 'patients', n.source_pointer,
       concat_ws('; ',
           CASE WHEN n.patient_key IS NULL THEN 'Missing patient_key' END,
           CASE WHEN n.age_band NOT IN ('0-17', '18-34', '35-49', '50-64', '65+') OR n.age_band IS NULL THEN 'Invalid age_band' END,
           CASE WHEN n.patient_rn > 1 THEN 'Duplicate patient_key after standardisation' END),
       n.raw_record
FROM _patient_norm n CROSS JOIN _run_context c
WHERE n.patient_key IS NULL OR n.age_band NOT IN ('0-17', '18-34', '35-49', '50-64', '65+') OR n.patient_rn > 1;

CREATE TEMP TABLE _valid_patients ON COMMIT DROP AS
SELECT patient_key, age_band
FROM _patient_norm
WHERE patient_key IS NOT NULL
  AND age_band IN ('0-17', '18-34', '35-49', '50-64', '65+')
  AND patient_rn = 1;

-- 3) Visits: a valid base visit needs its own valid fields and valid department/patient references.
CREATE TEMP TABLE _visit_norm ON COMMIT DROP AS
SELECT
    s.ctid::text AS source_pointer,
    upper(NULLIF(btrim(s.visit_id), '')) AS visit_id,
    upper(NULLIF(btrim(s.patient_key), '')) AS patient_key,
    try_timestamp(s.arrival_ts) AS arrival_ts,
    upper(NULLIF(btrim(s.department_id), '')) AS department_id,
    upper(NULLIF(btrim(s.disposition), '')) AS disposition,
    try_timestamp(s.departure_ts) AS departure_ts,
    NULLIF(btrim(s.departure_ts), '') AS departure_raw,
    row_number() OVER (PARTITION BY upper(NULLIF(btrim(s.visit_id), '')) ORDER BY s.ctid) AS visit_rn,
    jsonb_build_object('visit_id', s.visit_id, 'patient_key', s.patient_key, 'arrival_ts', s.arrival_ts,
                       'department_id', s.department_id, 'disposition', s.disposition, 'departure_ts', s.departure_ts) AS raw_record
FROM stg_visits s;

INSERT INTO etl_rejects (run_id, source_dataset, source_record_identifier, rejection_reason, raw_record)
SELECT c.run_id, 'visits', coalesce(n.visit_id, n.source_pointer),
       concat_ws('; ',
           CASE WHEN n.visit_id IS NULL THEN 'Missing visit_id' END,
           CASE WHEN n.patient_key IS NULL THEN 'Missing patient_key' END,
           CASE WHEN n.arrival_ts IS NULL THEN 'Invalid or missing arrival_ts' END,
           CASE WHEN n.department_id IS NULL OR d.department_id IS NULL THEN 'Invalid department reference' END,
           CASE WHEN n.patient_key IS NULL OR p.patient_key IS NULL THEN 'Invalid patient reference' END,
           CASE WHEN n.disposition IS NULL OR n.disposition NOT IN ('DISCHARGED', 'ADMITTED', 'TRANSFERRED') THEN 'Invalid or missing disposition' END,
           CASE WHEN n.departure_raw IS NOT NULL AND n.departure_ts IS NULL THEN 'Invalid departure_ts' END,
           CASE WHEN n.departure_ts IS NOT NULL AND n.arrival_ts IS NOT NULL AND n.departure_ts < n.arrival_ts THEN 'departure_ts is before arrival_ts' END,
           CASE WHEN n.visit_rn > 1 THEN 'Duplicate visit_id after standardisation' END),
       n.raw_record
FROM _visit_norm n
LEFT JOIN _valid_departments d ON d.department_id = n.department_id
LEFT JOIN _valid_patients p ON p.patient_key = n.patient_key
CROSS JOIN _run_context c
WHERE n.visit_id IS NULL OR n.patient_key IS NULL OR n.arrival_ts IS NULL
   OR d.department_id IS NULL OR p.patient_key IS NULL
   OR n.disposition IS NULL OR n.disposition NOT IN ('DISCHARGED', 'ADMITTED', 'TRANSFERRED')
   OR (n.departure_raw IS NOT NULL AND n.departure_ts IS NULL)
   OR (n.departure_ts IS NOT NULL AND n.arrival_ts IS NOT NULL AND n.departure_ts < n.arrival_ts)
   OR n.visit_rn > 1;

CREATE TEMP TABLE _valid_visit_base ON COMMIT DROP AS
SELECT n.visit_id, n.patient_key, n.arrival_ts, n.department_id, n.disposition, n.departure_ts, n.raw_record
FROM _visit_norm n
JOIN _valid_departments d ON d.department_id = n.department_id
JOIN _valid_patients p ON p.patient_key = n.patient_key
WHERE n.visit_id IS NOT NULL AND n.arrival_ts IS NOT NULL
  AND n.disposition IS NOT NULL AND n.disposition IN ('DISCHARGED', 'ADMITTED', 'TRANSFERRED')
  AND (n.departure_raw IS NULL OR n.departure_ts IS NOT NULL)
  AND (n.departure_ts IS NULL OR n.departure_ts >= n.arrival_ts)
  AND n.visit_rn = 1;

-- 4) Triage scale is a demo configuration: 1 (highest acuity) to 5 (lowest).
-- A triage row is valid only when it maps to a valid base visit and intervals are non-negative.
CREATE TEMP TABLE _triage_norm ON COMMIT DROP AS
SELECT
    s.ctid::text AS source_pointer,
    upper(NULLIF(btrim(s.visit_id), '')) AS visit_id,
    try_integer(s.triage_level) AS triage_level,
    try_timestamp(s.triage_ts) AS triage_ts,
    try_timestamp(s.provider_start_ts) AS provider_start_ts,
    row_number() OVER (PARTITION BY upper(NULLIF(btrim(s.visit_id), '')) ORDER BY s.ctid) AS triage_rn,
    jsonb_build_object('visit_id', s.visit_id, 'triage_level', s.triage_level, 'triage_ts', s.triage_ts,
                       'provider_start_ts', s.provider_start_ts) AS raw_record
FROM stg_triage s;

INSERT INTO etl_rejects (run_id, source_dataset, source_record_identifier, rejection_reason, raw_record)
SELECT c.run_id, 'triage', coalesce(n.visit_id, n.source_pointer),
       concat_ws('; ',
           CASE WHEN n.visit_id IS NULL OR v.visit_id IS NULL THEN 'Missing or invalid visit reference' END,
           CASE WHEN n.triage_level IS NULL OR n.triage_level NOT BETWEEN 1 AND 5 THEN 'Invalid triage_level; expected configured scale 1-5' END,
           CASE WHEN n.triage_ts IS NULL THEN 'Invalid or missing triage_ts' END,
           CASE WHEN n.provider_start_ts IS NULL THEN 'Invalid or missing provider_start_ts' END,
           CASE WHEN n.triage_ts IS NOT NULL AND v.arrival_ts IS NOT NULL AND n.triage_ts < v.arrival_ts THEN 'triage_ts is before arrival_ts' END,
           CASE WHEN n.provider_start_ts IS NOT NULL AND n.triage_ts IS NOT NULL AND n.provider_start_ts < n.triage_ts THEN 'provider_start_ts is before triage_ts' END,
           CASE WHEN n.triage_rn > 1 THEN 'Duplicate triage record for visit_id' END),
       n.raw_record
FROM _triage_norm n
LEFT JOIN _valid_visit_base v ON v.visit_id = n.visit_id
CROSS JOIN _run_context c
WHERE n.visit_id IS NULL OR v.visit_id IS NULL OR n.triage_level IS NULL OR n.triage_level NOT BETWEEN 1 AND 5
   OR n.triage_ts IS NULL OR n.provider_start_ts IS NULL
   OR (n.triage_ts IS NOT NULL AND v.arrival_ts IS NOT NULL AND n.triage_ts < v.arrival_ts)
   OR (n.provider_start_ts IS NOT NULL AND n.triage_ts IS NOT NULL AND n.provider_start_ts < n.triage_ts)
   OR n.triage_rn > 1;

CREATE TEMP TABLE _valid_triage ON COMMIT DROP AS
SELECT n.visit_id, n.triage_level, n.triage_ts, n.provider_start_ts
FROM _triage_norm n
JOIN _valid_visit_base v ON v.visit_id = n.visit_id
WHERE n.triage_level BETWEEN 1 AND 5
  AND n.triage_ts IS NOT NULL AND n.provider_start_ts IS NOT NULL
  AND n.triage_ts >= v.arrival_ts AND n.provider_start_ts >= n.triage_ts
  AND n.triage_rn = 1;

-- Valid visits without one valid triage record are explicitly rejected rather than silently dropped.
INSERT INTO etl_rejects (run_id, source_dataset, source_record_identifier, rejection_reason, raw_record)
SELECT c.run_id, 'visits', v.visit_id, 'No valid matching triage record; excluded from fact_ed_visit', v.raw_record
FROM _valid_visit_base v
LEFT JOIN _valid_triage t ON t.visit_id = v.visit_id
CROSS JOIN _run_context c
WHERE t.visit_id IS NULL;

-- 5) Bed observations: preserve historical snapshots, reject impossible capacity numbers.
CREATE TEMP TABLE _bed_norm ON COMMIT DROP AS
SELECT
    s.ctid::text AS source_pointer,
    try_timestamp(s.snapshot_ts) AS snapshot_ts,
    upper(NULLIF(btrim(s.department_id), '')) AS department_id,
    try_integer(s.occupied_beds) AS occupied_beds,
    try_integer(s.available_beds) AS available_beds,
    try_integer(s.staffed_beds) AS staffed_beds,
    row_number() OVER (
        PARTITION BY upper(NULLIF(btrim(s.department_id), '')), try_timestamp(s.snapshot_ts)
        ORDER BY s.ctid
    ) AS bed_rn,
    jsonb_build_object('snapshot_ts', s.snapshot_ts, 'department_id', s.department_id, 'occupied_beds', s.occupied_beds,
                       'available_beds', s.available_beds, 'staffed_beds', s.staffed_beds) AS raw_record
FROM stg_bed_status s;

INSERT INTO etl_rejects (run_id, source_dataset, source_record_identifier, rejection_reason, raw_record)
SELECT c.run_id, 'bed_status', n.source_pointer,
       concat_ws('; ',
           CASE WHEN n.snapshot_ts IS NULL THEN 'Invalid or missing snapshot_ts' END,
           CASE WHEN n.department_id IS NULL OR d.department_id IS NULL THEN 'Invalid department reference' END,
           CASE WHEN n.occupied_beds IS NULL OR n.occupied_beds < 0 THEN 'Invalid occupied_beds' END,
           CASE WHEN n.available_beds IS NULL OR n.available_beds < 0 THEN 'Invalid available_beds' END,
           CASE WHEN n.staffed_beds IS NULL OR n.staffed_beds <= 0 THEN 'Invalid staffed_beds' END,
           CASE WHEN n.occupied_beds IS NOT NULL AND n.staffed_beds IS NOT NULL AND n.occupied_beds > n.staffed_beds THEN 'occupied_beds exceeds staffed_beds' END,
           CASE WHEN n.available_beds IS NOT NULL AND n.staffed_beds IS NOT NULL AND n.available_beds > n.staffed_beds THEN 'available_beds exceeds staffed_beds' END,
           CASE WHEN n.occupied_beds IS NOT NULL AND n.available_beds IS NOT NULL AND n.staffed_beds IS NOT NULL AND n.occupied_beds + n.available_beds > n.staffed_beds THEN 'occupied_beds + available_beds exceeds staffed_beds' END,
           CASE WHEN n.bed_rn > 1 THEN 'Duplicate department_id and snapshot_ts' END),
       n.raw_record
FROM _bed_norm n
LEFT JOIN _valid_departments d ON d.department_id = n.department_id
CROSS JOIN _run_context c
WHERE n.snapshot_ts IS NULL OR d.department_id IS NULL
   OR n.occupied_beds IS NULL OR n.occupied_beds < 0
   OR n.available_beds IS NULL OR n.available_beds < 0
   OR n.staffed_beds IS NULL OR n.staffed_beds <= 0
   OR n.occupied_beds > n.staffed_beds OR n.available_beds > n.staffed_beds
   OR n.occupied_beds + n.available_beds > n.staffed_beds
   OR n.bed_rn > 1;

CREATE TEMP TABLE _valid_beds ON COMMIT DROP AS
SELECT n.snapshot_ts, n.department_id, n.occupied_beds, n.available_beds, n.staffed_beds
FROM _bed_norm n JOIN _valid_departments d ON d.department_id = n.department_id
WHERE n.snapshot_ts IS NOT NULL AND n.occupied_beds >= 0 AND n.available_beds >= 0 AND n.staffed_beds > 0
  AND n.occupied_beds <= n.staffed_beds AND n.available_beds <= n.staffed_beds
  AND n.occupied_beds + n.available_beds <= n.staffed_beds
  AND n.bed_rn = 1;

-- 6) Rebuild star-schema contents. Staging is intentionally not truncated here.
TRUNCATE TABLE fact_ed_visit, fact_bed_snapshot, dim_date, dim_department, dim_patient RESTART IDENTITY;

INSERT INTO dim_department (department_id, department_name, department_type)
SELECT department_id, department_name, department_type
FROM _valid_departments
ORDER BY department_id;

INSERT INTO dim_patient (patient_key, age_band)
SELECT patient_key, age_band
FROM _valid_patients
ORDER BY patient_key;

INSERT INTO dim_date (date_key, full_date, calendar_year, calendar_month, month_name, day_of_month, day_name, iso_day_of_week, is_weekend)
SELECT
    to_char(d.full_date, 'YYYYMMDD')::integer,
    d.full_date,
    extract(year FROM d.full_date)::smallint,
    extract(month FROM d.full_date)::smallint,
    to_char(d.full_date, 'FMMonth'),
    extract(day FROM d.full_date)::smallint,
    to_char(d.full_date, 'FMDay'),
    extract(isodow FROM d.full_date)::smallint,
    extract(isodow FROM d.full_date) IN (6, 7)
FROM (
    SELECT arrival_ts::date AS full_date FROM _valid_visit_base v JOIN _valid_triage t ON t.visit_id = v.visit_id
    UNION
    SELECT snapshot_ts::date AS full_date FROM _valid_beds
) d
ORDER BY d.full_date;

INSERT INTO fact_ed_visit (
    visit_id, patient_key, arrival_date_key, department_key, arrival_ts, triage_ts, provider_start_ts, departure_ts,
    triage_level, disposition, arrival_to_triage_minutes, triage_to_provider_minutes, ed_length_of_stay_minutes
)
SELECT
    v.visit_id, v.patient_key, to_char(v.arrival_ts::date, 'YYYYMMDD')::integer, d.department_key,
    v.arrival_ts, t.triage_ts, t.provider_start_ts, v.departure_ts, t.triage_level, v.disposition,
    round((extract(epoch FROM (t.triage_ts - v.arrival_ts)) / 60.0)::numeric, 2),
    round((extract(epoch FROM (t.provider_start_ts - t.triage_ts)) / 60.0)::numeric, 2),
    CASE WHEN v.departure_ts IS NULL THEN NULL ELSE round((extract(epoch FROM (v.departure_ts - v.arrival_ts)) / 60.0)::numeric, 2) END
FROM _valid_visit_base v
JOIN _valid_triage t ON t.visit_id = v.visit_id
JOIN dim_department d ON d.department_id = v.department_id;

INSERT INTO fact_bed_snapshot (
    snapshot_date_key, department_key, snapshot_ts, occupied_beds, available_beds, staffed_beds, occupancy_pct
)
SELECT
    to_char(b.snapshot_ts::date, 'YYYYMMDD')::integer, d.department_key, b.snapshot_ts,
    b.occupied_beds, b.available_beds, b.staffed_beds,
    round((100.0 * b.occupied_beds / NULLIF(b.staffed_beds, 0))::numeric, 2)
FROM _valid_beds b
JOIN dim_department d ON d.department_id = b.department_id;

UPDATE etl_runs r
SET completed_at = clock_timestamp(), status = 'SUCCESS'
FROM _run_context c
WHERE r.run_id = c.run_id;

-- Useful validation output for the run just completed.
SELECT 'staging rows' AS metric,
       (SELECT count(*) FROM stg_visits) AS visits,
       (SELECT count(*) FROM stg_triage) AS triage,
       (SELECT count(*) FROM stg_bed_status) AS bed_status,
       (SELECT count(*) FROM stg_departments) AS departments,
       (SELECT count(*) FROM stg_patients) AS patients;

SELECT 'warehouse rows' AS metric,
       (SELECT count(*) FROM fact_ed_visit) AS fact_ed_visit,
       (SELECT count(*) FROM fact_bed_snapshot) AS fact_bed_snapshot,
       (SELECT count(*) FROM dim_department) AS dim_department,
       (SELECT count(*) FROM dim_patient) AS dim_patient;

SELECT r.source_dataset, r.rejection_reason, count(*) AS rejected_rows
FROM etl_rejects r JOIN _run_context c ON c.run_id = r.run_id
GROUP BY r.source_dataset, r.rejection_reason
ORDER BY r.source_dataset, r.rejection_reason;

COMMIT;
