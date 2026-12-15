class UpdateReportingPatientVisitsTableFunctionSetBased < ActiveRecord::Migration[6.1]
  # The previous version ran three LATERAL "latest row per patient" lookups for every patient,
  # which is random I/O that gets very slow on a cold cache. This version finds the latest
  # encounter, prescription drug and appointment per patient in one pass over each table and
  # hash-joins them. Month boundaries are compared as ranges instead of to_char strings.
  # Index scans are off inside the function: with random_page_cost tuned for SSDs, the planner
  # otherwise reads each whole table through its patient_id index, which is random I/O again.
  def up
    execute <<~SQL
      CREATE OR REPLACE FUNCTION simple_reporting.reporting_patient_visits_table_function(date) RETURNS SETOF simple_reporting.reporting_patient_visits
      LANGUAGE plpgsql
      SET enable_indexscan TO 'off'
      AS $_$
      DECLARE
        month_end_date date := ($1 + interval '1 month')::date;
        month_end_utc timestamp := timezone('UTC'::text, timezone(current_setting('TIMEZONE'::text), ($1 + interval '1 month')::timestamp without time zone));
      BEGIN
      RETURN QUERY
        WITH p AS (
          SELECT p_1.id,
            p_1.registration_facility_id,
            p_1.assigned_facility_id,
            p_1.diagnosed_confirmed_at,
            cal.month_date,
            cal.month,
            cal.quarter,
            cal.year,
            cal.month_string,
            cal.quarter_string
          FROM public.patients p_1
          JOIN public.reporting_months cal ON cal.month_date = $1
          WHERE p_1.deleted_at IS NULL
            AND p_1.diagnosed_confirmed_at IS NOT NULL
            AND p_1.diagnosed_confirmed_at < month_end_utc
        ),
        e AS (
          SELECT DISTINCT ON (encounters.patient_id) encounters.patient_id,
            timezone('UTC'::text, timezone(current_setting('TIMEZONE'::text), (encounters.encountered_on)::timestamp without time zone)) AS recorded_at,
            encounters.id,
            encounters.facility_id
          FROM public.encounters
          WHERE encounters.deleted_at IS NULL
            AND encounters.encountered_on < month_end_date
          ORDER BY encounters.patient_id, encounters.encountered_on DESC, encounters.device_created_at DESC, encounters.id
        ),
        pd AS (
          SELECT DISTINCT ON (prescription_drugs.patient_id) prescription_drugs.patient_id,
            prescription_drugs.device_created_at AS recorded_at,
            prescription_drugs.id,
            prescription_drugs.facility_id
          FROM public.prescription_drugs
          WHERE prescription_drugs.deleted_at IS NULL
            AND prescription_drugs.device_created_at < month_end_utc
          ORDER BY prescription_drugs.patient_id, prescription_drugs.device_created_at DESC, prescription_drugs.id
        ),
        app AS (
          SELECT DISTINCT ON (appointments.patient_id) appointments.patient_id,
            appointments.device_created_at AS recorded_at,
            appointments.id,
            appointments.creation_facility_id
          FROM public.appointments
          WHERE appointments.deleted_at IS NULL
            AND appointments.device_created_at < month_end_utc
          ORDER BY appointments.patient_id, appointments.device_created_at DESC, appointments.id
        )
        SELECT p.id AS patient_id,
          p.month_date,
          p.month,
          p.quarter,
          p.year,
          p.month_string,
          p.quarter_string,
          p.assigned_facility_id,
          p.registration_facility_id,
          timezone('UTC'::text, timezone('UTC'::text, p.diagnosed_confirmed_at)) AS patient_recorded_at,
          e.id AS encounter_id,
          e.facility_id AS encounter_facility_id,
          timezone('UTC'::text, timezone('UTC'::text, e.recorded_at)) AS encounter_recorded_at,
          pd.id AS prescription_drug_id,
          pd.facility_id AS prescription_drug_facility_id,
          timezone('UTC'::text, timezone('UTC'::text, pd.recorded_at)) AS prescription_drug_recorded_at,
          app.id AS appointment_id,
          app.creation_facility_id AS appointment_creation_facility_id,
          timezone('UTC'::text, timezone('UTC'::text, app.recorded_at)) AS appointment_recorded_at,
          array_remove(ARRAY[
              CASE
                  WHEN (to_char(timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('utc'::text, e.recorded_at)), 'YYYY-MM'::text) = p.month_string) THEN e.facility_id
                  ELSE NULL::uuid
              END,
              CASE
                  WHEN (to_char(timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('utc'::text, pd.recorded_at)), 'YYYY-MM'::text) = p.month_string) THEN pd.facility_id
                  ELSE NULL::uuid
              END,
              CASE
                  WHEN (to_char(timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('utc'::text, app.recorded_at)), 'YYYY-MM'::text) = p.month_string) THEN app.creation_facility_id
                  ELSE NULL::uuid
              END], NULL::uuid) AS visited_facility_ids,
          timezone('UTC'::text, timezone('UTC'::text, GREATEST(e.recorded_at, pd.recorded_at, app.recorded_at))) AS visited_at,
          (((p.year - date_part('year'::text, timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('utc'::text, p.diagnosed_confirmed_at)))) * (12)::double precision) + (p.month - date_part('month'::text, timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('utc'::text, p.diagnosed_confirmed_at))))) AS months_since_registration,
          (((p.year - date_part('year'::text, timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('utc'::text, p.diagnosed_confirmed_at)))) * (4)::double precision) + (p.quarter - date_part('quarter'::text, timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('utc'::text, p.diagnosed_confirmed_at))))) AS quarters_since_registration,
          (((p.year - date_part('year'::text, timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('UTC'::text, GREATEST(e.recorded_at, pd.recorded_at, app.recorded_at))))) * (12)::double precision) + (p.month - date_part('month'::text, timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('UTC'::text, GREATEST(e.recorded_at, pd.recorded_at, app.recorded_at)))))) AS months_since_visit,
          (((p.year - date_part('year'::text, timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('UTC'::text, GREATEST(e.recorded_at, pd.recorded_at, app.recorded_at))))) * (4)::double precision) + (p.quarter - date_part('quarter'::text, timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('UTC'::text, GREATEST(e.recorded_at, pd.recorded_at, app.recorded_at)))))) AS quarters_since_visit
        FROM p
        LEFT JOIN e ON e.patient_id = p.id
        LEFT JOIN pd ON pd.patient_id = p.id
        LEFT JOIN app ON app.patient_id = p.id;
      END;
      $_$;
    SQL
  end

  def down
    execute <<~SQL
      CREATE OR REPLACE FUNCTION simple_reporting.reporting_patient_visits_table_function(date) RETURNS SETOF simple_reporting.reporting_patient_visits
      LANGUAGE plpgsql
      AS $_$
      BEGIN
      RETURN QUERY
        SELECT DISTINCT ON (p.id, p.month_date) p.id AS patient_id,
          p.month_date,
          p.month,
          p.quarter,
          p.year,
          p.month_string,
          p.quarter_string,
          p.assigned_facility_id,
          p.registration_facility_id,
          timezone('UTC'::text, timezone('UTC'::text, p.diagnosed_confirmed_at)) AS patient_recorded_at,
          e.id AS encounter_id,
          e.facility_id AS encounter_facility_id,
          timezone('UTC'::text, timezone('UTC'::text, e.recorded_at)) AS encounter_recorded_at,
          pd.id AS prescription_drug_id,
          pd.facility_id AS prescription_drug_facility_id,
          timezone('UTC'::text, timezone('UTC'::text, pd.recorded_at)) AS prescription_drug_recorded_at,
          app.id AS appointment_id,
          app.creation_facility_id AS appointment_creation_facility_id,
          timezone('UTC'::text, timezone('UTC'::text, app.recorded_at)) AS appointment_recorded_at,
          array_remove(ARRAY[
              CASE
                  WHEN (to_char(timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('utc'::text, e.recorded_at)), 'YYYY-MM'::text) = p.month_string) THEN e.facility_id
                  ELSE NULL::uuid
              END,
              CASE
                  WHEN (to_char(timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('utc'::text, pd.recorded_at)), 'YYYY-MM'::text) = p.month_string) THEN pd.facility_id
                  ELSE NULL::uuid
              END,
              CASE
                  WHEN (to_char(timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('utc'::text, app.recorded_at)), 'YYYY-MM'::text) = p.month_string) THEN app.creation_facility_id
                  ELSE NULL::uuid
              END], NULL::uuid) AS visited_facility_ids,
          timezone('UTC'::text, timezone('UTC'::text, GREATEST(e.recorded_at, pd.recorded_at, app.recorded_at))) AS visited_at,
          (((p.year - date_part('year'::text, timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('utc'::text, p.diagnosed_confirmed_at)))) * (12)::double precision) + (p.month - date_part('month'::text, timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('utc'::text, p.diagnosed_confirmed_at))))) AS months_since_registration,
          (((p.year - date_part('year'::text, timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('utc'::text, p.diagnosed_confirmed_at)))) * (4)::double precision) + (p.quarter - date_part('quarter'::text, timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('utc'::text, p.diagnosed_confirmed_at))))) AS quarters_since_registration,
          (((p.year - date_part('year'::text, timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('UTC'::text, GREATEST(e.recorded_at, pd.recorded_at, app.recorded_at))))) * (12)::double precision) + (p.month - date_part('month'::text, timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('UTC'::text, GREATEST(e.recorded_at, pd.recorded_at, app.recorded_at)))))) AS months_since_visit,
          (((p.year - date_part('year'::text, timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('UTC'::text, GREATEST(e.recorded_at, pd.recorded_at, app.recorded_at))))) * (4)::double precision) + (p.quarter - date_part('quarter'::text, timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('UTC'::text, GREATEST(e.recorded_at, pd.recorded_at, app.recorded_at)))))) AS quarters_since_visit
        FROM (((( SELECT p_1.id,
              p_1.registration_facility_id,
              p_1.deleted_at,
              p_1.assigned_facility_id,
              p_1.diagnosed_confirmed_at,
              cal.month_date,
              cal.month,
              cal.quarter,
              cal.year,
              cal.month_string,
              cal.quarter_string
            FROM (public.patients p_1
              JOIN public.reporting_months cal ON ((to_char(timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('utc'::text, p_1.diagnosed_confirmed_at)), 'YYYY-MM'::text) <= cal.month_string)))
            WHERE (p_1.deleted_at IS NULL AND p_1.diagnosed_confirmed_at IS NOT NULL)
              AND cal.month_date = $1
            ) p
          LEFT JOIN LATERAL ( SELECT timezone('UTC'::text, timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), (encounters.encountered_on)::timestamp without time zone)) AS recorded_at,
              encounters.id,
              encounters.facility_id
            FROM public.encounters
            WHERE ((encounters.patient_id = p.id) AND (to_char((encounters.encountered_on)::timestamp with time zone, 'YYYY-MM'::text) <= p.month_string) AND (encounters.deleted_at IS NULL))
            ORDER BY encounters.encountered_on DESC
            LIMIT 1) e ON (true))
          LEFT JOIN LATERAL ( SELECT prescription_drugs.device_created_at AS recorded_at,
              prescription_drugs.id,
              prescription_drugs.facility_id
            FROM public.prescription_drugs
            WHERE ((prescription_drugs.patient_id = p.id) AND (to_char(timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('UTC'::text, prescription_drugs.device_created_at)), 'YYYY-MM'::text) <= p.month_string) AND (prescription_drugs.deleted_at IS NULL))
            ORDER BY prescription_drugs.device_created_at DESC
            LIMIT 1) pd ON (true))
          LEFT JOIN LATERAL ( SELECT appointments.device_created_at AS recorded_at,
              appointments.id,
              appointments.creation_facility_id
            FROM public.appointments
            WHERE ((appointments.patient_id = p.id) AND (to_char(timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('UTC'::text, appointments.device_created_at)), 'YYYY-MM'::text) <= p.month_string) AND (appointments.deleted_at IS NULL))
            ORDER BY appointments.device_created_at DESC
            LIMIT 1) app ON (true))
        ORDER BY p.id, p.month_date, (timezone('UTC'::text, timezone('UTC'::text, GREATEST(e.recorded_at, pd.recorded_at, app.recorded_at)))) DESC;
      END;
      $_$;
    SQL
  end
end
