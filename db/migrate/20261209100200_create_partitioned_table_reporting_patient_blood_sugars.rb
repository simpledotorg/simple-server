class CreatePartitionedTableReportingPatientBloodSugars < ActiveRecord::Migration[6.1]
  def up
    execute <<~SQL
      CREATE TABLE IF NOT EXISTS simple_reporting.reporting_patient_blood_sugars (
        month_date date,
        month double precision,
        quarter double precision,
        year double precision,
        month_string text,
        quarter_string text,
        blood_sugar_recorded_at timestamp without time zone,
        blood_sugar_id uuid,
        patient_id uuid,
        blood_sugar_type character varying,
        blood_sugar_value numeric,
        blood_sugar_facility_id uuid,
        blood_sugar_risk_state text,
        patient_registered_at timestamp without time zone,
        patient_assigned_facility_id uuid,
        patient_registration_facility_id uuid,
        months_since_registration double precision,
        quarters_since_registration double precision,
        months_since_bs double precision,
        quarters_since_bs double precision
      )
      PARTITION BY LIST (month_date);
    SQL

    add_index "simple_reporting.reporting_patient_blood_sugars", ["month_date", "patient_id"], name: "patient_blood_sugars_month_date_patient_id", unique: true

    execute <<~SQL
      CREATE OR REPLACE FUNCTION simple_reporting.reporting_patient_blood_sugars_table_function(date) RETURNS SETOF simple_reporting.reporting_patient_blood_sugars
      LANGUAGE plpgsql
      AS $_$
      BEGIN
      RETURN QUERY
        SELECT DISTINCT ON (bs.patient_id, cal.month_date) cal.month_date,
          cal.month,
          cal.quarter,
          cal.year,
          cal.month_string,
          cal.quarter_string,
          timezone('UTC'::text, timezone('UTC'::text, bs.recorded_at)) AS blood_sugar_recorded_at,
          bs.id AS blood_sugar_id,
          bs.patient_id,
          bs.blood_sugar_type,
          bs.blood_sugar_value,
          bs.facility_id AS blood_sugar_facility_id,
              CASE
                  WHEN (((bs.blood_sugar_type)::text = 'random'::text) OR ((bs.blood_sugar_type)::text = 'post_prandial'::text)) THEN
                  CASE
                      WHEN (bs.blood_sugar_value < 200.0) THEN 'bs_below_200'::text
                      WHEN ((bs.blood_sugar_value >= 200.0) AND (bs.blood_sugar_value < 300.0)) THEN 'bs_200_to_300'::text
                      WHEN (bs.blood_sugar_value >= 300.0) THEN 'bs_over_300'::text
                      ELSE NULL::text
                  END
                  WHEN ((bs.blood_sugar_type)::text = 'fasting'::text) THEN
                  CASE
                      WHEN (bs.blood_sugar_value < 126.0) THEN 'bs_below_200'::text
                      WHEN ((bs.blood_sugar_value >= 126.0) AND (bs.blood_sugar_value < 200.0)) THEN 'bs_200_to_300'::text
                      WHEN (bs.blood_sugar_value >= 200.0) THEN 'bs_over_300'::text
                      ELSE NULL::text
                  END
                  WHEN ((bs.blood_sugar_type)::text = 'hba1c'::text) THEN
                  CASE
                      WHEN (bs.blood_sugar_value < 7.0) THEN 'bs_below_200'::text
                      WHEN ((bs.blood_sugar_value >= 7.0) AND (bs.blood_sugar_value < 9.0)) THEN 'bs_200_to_300'::text
                      WHEN (bs.blood_sugar_value >= 9.0) THEN 'bs_over_300'::text
                      ELSE NULL::text
                  END
                  ELSE NULL::text
              END AS blood_sugar_risk_state,
          timezone('UTC'::text, timezone('UTC'::text, p.diagnosed_confirmed_at)) AS patient_registered_at,
          p.assigned_facility_id AS patient_assigned_facility_id,
          p.registration_facility_id AS patient_registration_facility_id,
          (((cal.year - date_part('year'::text, timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('UTC'::text, p.diagnosed_confirmed_at)))) * (12)::double precision) + (cal.month - date_part('month'::text, timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('UTC'::text, p.diagnosed_confirmed_at))))) AS months_since_registration,
          (((cal.year - date_part('year'::text, timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('UTC'::text, p.diagnosed_confirmed_at)))) * (4)::double precision) + (cal.quarter - date_part('quarter'::text, timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('UTC'::text, p.diagnosed_confirmed_at))))) AS quarters_since_registration,
          (((cal.year - date_part('year'::text, timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('UTC'::text, bs.recorded_at)))) * (12)::double precision) + (cal.month - date_part('month'::text, timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('UTC'::text, bs.recorded_at))))) AS months_since_bs,
          (((cal.year - date_part('year'::text, timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('UTC'::text, bs.recorded_at)))) * (4)::double precision) + (cal.quarter - date_part('quarter'::text, timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('UTC'::text, bs.recorded_at))))) AS quarters_since_bs
        FROM ((public.blood_sugars bs
          JOIN public.reporting_months cal ON ((to_char(timezone(( SELECT current_setting('TIMEZONE'::text) AS current_setting), timezone('UTC'::text, bs.recorded_at)), 'YYYY-MM'::text) <= to_char((cal.month_date)::timestamp with time zone, 'YYYY-MM'::text))))
          JOIN public.patients p ON (((bs.patient_id = p.id) AND (p.deleted_at IS NULL) AND (p.diagnosed_confirmed_at IS NOT NULL))))
        WHERE (bs.deleted_at IS NULL)
          AND cal.month_date = $1
        ORDER BY bs.patient_id, cal.month_date, bs.recorded_at DESC;
      END;
      $_$;
    SQL
  end

  def down
    execute <<~SQL
      DROP FUNCTION IF EXISTS simple_reporting.reporting_patient_blood_sugars_table_function(date);
    SQL

    drop_table "simple_reporting.reporting_patient_blood_sugars"
  end
end
