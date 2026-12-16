class DisableNestloopForReportingFacilityAppointmentScheduledDaysTableFunction < ActiveRecord::Migration[6.1]
  def up
    execute <<~SQL
      ALTER FUNCTION simple_reporting.reporting_facility_appointment_scheduled_days_table_function(date)
        SET enable_nestloop TO 'off';
    SQL
  end

  def down
    execute <<~SQL
      ALTER FUNCTION simple_reporting.reporting_facility_appointment_scheduled_days_table_function(date)
        RESET enable_nestloop;
    SQL
  end
end
