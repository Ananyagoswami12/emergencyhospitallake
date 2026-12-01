-- Emergency & Hospital Resource Intelligence: PostgreSQL schema
-- Execute with: psql -v ON_ERROR_STOP=1 -U dw -d dw -f /sql/01_schema.sql
-- Staging column order deliberately matches each CSV header for COPY ... CSV HEADER.

\set ON_ERROR_STOP on

CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE OR REPLACE FUNCTION try_timestamp(p_value text)
RETURNS timestamp
LANGUAGE plpgsql
IMMUTABLE
AS $$
BEGIN
    IF NULLIF(btrim(p_value), '') IS NULL THEN
        RETURN NULL;
    END IF;
    RETURN btrim(p_value)::timestamp;
EXCEPTION WHEN others THEN
    RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION try_integer(p_value text)
RETURNS integer
LANGUAGE plpgsql
IMMUTABLE
AS $$
BEGIN
    IF NULLIF(btrim(p_value), '') IS NULL THEN
        RETURN NULL;
    END IF;
    RETURN btrim(p_value)::integer;
EXCEPTION WHEN others THEN
    RETURN NULL;
END;
$$;

CREATE TABLE IF NOT EXISTS etl_runs (
    run_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    started_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    completed_at timestamptz,
    status text NOT NULL DEFAULT 'RUNNING' CHECK (status IN ('RUNNING', 'SUCCESS', 'FAILED')),
    notes text
);

CREATE TABLE IF NOT EXISTS etl_rejects (
    reject_id bigserial PRIMARY KEY,
    run_id uuid NOT NULL REFERENCES etl_runs(run_id),
    source_dataset text NOT NULL,
    source_record_identifier text,
    rejection_reason text NOT NULL,
    raw_record jsonb NOT NULL,
    rejected_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX IF NOT EXISTS ix_etl_rejects_run_source ON etl_rejects(run_id, source_dataset);

-- Raw staging: text preserves original malformed values until validation in 02_transform.sql.
CREATE TABLE IF NOT EXISTS stg_visits (
    visit_id text,
    patient_key text,
    arrival_ts text,
    department_id text,
    disposition text,
    departure_ts text
);
CREATE TABLE IF NOT EXISTS stg_triage (
    visit_id text,
    triage_level text,
    triage_ts text,
    provider_start_ts text
);
CREATE TABLE IF NOT EXISTS stg_bed_status (
    snapshot_ts text,
    department_id text,
    occupied_beds text,
    available_beds text,
    staffed_beds text
);
CREATE TABLE IF NOT EXISTS stg_departments (
    department_id text,
    department_name text,
    department_type text
);
CREATE TABLE IF NOT EXISTS stg_patients (
    patient_key text,
    age_band text
);

CREATE TABLE IF NOT EXISTS dim_date (
    date_key integer PRIMARY KEY,
    full_date date NOT NULL UNIQUE,
    calendar_year smallint NOT NULL,
    calendar_month smallint NOT NULL CHECK (calendar_month BETWEEN 1 AND 12),
    month_name text NOT NULL,
    day_of_month smallint NOT NULL CHECK (day_of_month BETWEEN 1 AND 31),
    day_name text NOT NULL,
    iso_day_of_week smallint NOT NULL CHECK (iso_day_of_week BETWEEN 1 AND 7),
    is_weekend boolean NOT NULL
);

CREATE TABLE IF NOT EXISTS dim_department (
    department_key integer GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    department_id text NOT NULL UNIQUE,
    department_name text NOT NULL,
    department_type text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);

CREATE TABLE IF NOT EXISTS dim_patient (
    patient_key text PRIMARY KEY,
    age_band text NOT NULL CHECK (age_band IN ('0-17', '18-34', '35-49', '50-64', '65+'))
);

-- Grain: one accepted, de-duplicated ED visit with a valid associated triage record.
CREATE TABLE IF NOT EXISTS fact_ed_visit (
    visit_id text PRIMARY KEY,
    patient_key text NOT NULL REFERENCES dim_patient(patient_key),
    arrival_date_key integer NOT NULL REFERENCES dim_date(date_key),
    department_key integer NOT NULL REFERENCES dim_department(department_key),
    arrival_ts timestamp NOT NULL,
    triage_ts timestamp NOT NULL,
    provider_start_ts timestamp NOT NULL,
    departure_ts timestamp,
    triage_level smallint NOT NULL CHECK (triage_level BETWEEN 1 AND 5),
    disposition text NOT NULL CHECK (disposition IN ('DISCHARGED', 'ADMITTED', 'TRANSFERRED')),
    arrival_to_triage_minutes numeric(10,2) NOT NULL CHECK (arrival_to_triage_minutes >= 0),
    triage_to_provider_minutes numeric(10,2) NOT NULL CHECK (triage_to_provider_minutes >= 0),
    ed_length_of_stay_minutes numeric(10,2) CHECK (ed_length_of_stay_minutes IS NULL OR ed_length_of_stay_minutes >= 0),
    loaded_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX IF NOT EXISTS ix_fact_ed_visit_arrival_date ON fact_ed_visit(arrival_date_key);
CREATE INDEX IF NOT EXISTS ix_fact_ed_visit_department ON fact_ed_visit(department_key);
CREATE INDEX IF NOT EXISTS ix_fact_ed_visit_arrival_ts ON fact_ed_visit(arrival_ts);

-- Grain: one accepted bed-capacity observation for one department and snapshot timestamp.
CREATE TABLE IF NOT EXISTS fact_bed_snapshot (
    bed_snapshot_key bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    snapshot_date_key integer NOT NULL REFERENCES dim_date(date_key),
    department_key integer NOT NULL REFERENCES dim_department(department_key),
    snapshot_ts timestamp NOT NULL,
    occupied_beds integer NOT NULL CHECK (occupied_beds >= 0),
    available_beds integer NOT NULL CHECK (available_beds >= 0),
    staffed_beds integer NOT NULL CHECK (staffed_beds > 0),
    occupancy_pct numeric(7,2) NOT NULL CHECK (occupancy_pct BETWEEN 0 AND 100),
    loaded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    CONSTRAINT uq_fact_bed_snapshot UNIQUE (department_key, snapshot_ts),
    CONSTRAINT ck_bed_snapshot_capacity CHECK (occupied_beds + available_beds <= staffed_beds)
);
CREATE INDEX IF NOT EXISTS ix_fact_bed_snapshot_time ON fact_bed_snapshot(snapshot_ts DESC);
CREATE INDEX IF NOT EXISTS ix_fact_bed_snapshot_department ON fact_bed_snapshot(department_key);

COMMENT ON TABLE fact_ed_visit IS 'Fact grain: one accepted ED visit joined to exactly one valid triage record.';
COMMENT ON TABLE fact_bed_snapshot IS 'Fact grain: one accepted bed-status observation per department and timestamp.';
COMMENT ON COLUMN fact_ed_visit.arrival_to_triage_minutes IS 'Arrival-to-triage interval; not total ED length of stay.';
COMMENT ON COLUMN fact_ed_visit.triage_to_provider_minutes IS 'Triage-completion-to-provider-start interval; not total ED length of stay.';
