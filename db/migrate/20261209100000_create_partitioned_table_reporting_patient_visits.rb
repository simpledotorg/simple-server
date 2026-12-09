class CreatePartitionedTableReportingPatientVisits < ActiveRecord::Migration[6.1]
  def up
    execute <<~SQL
      CREATE TABLE IF NOT EXISTS simple_reporting.reporting_patient_visits (
        patient_id uuid,
        month_date date,
        month double precision,
        quarter double precision,
        year double precision,
        month_string text,
        quarter_string text,
        assigned_facility_id uuid,
        registration_facility_id uuid,
        patient_recorded_at timestamp without time zone,
        encounter_id uuid,
        encounter_facility_id uuid,
        encounter_recorded_at timestamp without time zone,
        prescription_drug_id uuid,
        prescription_drug_facility_id uuid,
        prescription_drug_recorded_at timestamp without time zone,
        appointment_id uuid,
        appointment_creation_facility_id uuid,
        appointment_recorded_at timestamp without time zone,
        visited_facility_ids uuid[],
        visited_at timestamp without time zone,
        months_since_registration double precision,
        quarters_since_registration double precision,
        months_since_visit double precision,
        quarters_since_visit double precision
      )
      PARTITION BY LIST (month_date);
    SQL

    add_index "simple_reporting.reporting_patient_visits", ["month_date", "patient_id"], name: "patient_visits_patient_id_month_date", unique: true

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

  def down
    execute <<~SQL
      DROP FUNCTION IF EXISTS simple_reporting.reporting_patient_visits_table_function(date);
    SQL

    drop_table "simple_reporting.reporting_patient_visits"
  end
end
