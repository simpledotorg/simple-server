module Reports
  class OverdueCalls < Reports::View
    self.table_name = "reporting_overdue_calls"

    def self.materialized?
      false
    end

    def self.partitioned?
      true
    end
  end
end
