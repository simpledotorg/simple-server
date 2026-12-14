module Reports
  class PatientVisit < Reports::View
    self.table_name = "reporting_patient_visits"
    belongs_to :patient

    def self.materialized?
      false
    end

    def self.partitioned?
      true
    end
  end
end
