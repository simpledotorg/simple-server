class RefreshReportingPartitionedTableJob
  include Sidekiq::Worker

  sidekiq_options queue: :default

  def perform(reporting_month, table_name)
    Rails.logger.info "Starting refresh for '#{table_name}' for month '#{reporting_month}' at #{Time.now.utc}"
    Reports::View.refresh_partition(reporting_month, table_name)
  end
end
