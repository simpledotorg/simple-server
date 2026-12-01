# Create, preview and cancel monthly SMS reminder campaigns that use the
# per-UHC settings from Admin::SmsReminderSettingsController.
class Admin::SmsCampaignsController < AdminController
  include Admin::SmsCampaignsFeature

  INDEX_LIMIT = 36

  def index
    @experiments = Experimentation::Experiment.with_discarded
      .where(experiment_type: %w[current_patients stale_patients])
      .order(start_time: :desc)
      .limit(INDEX_LIMIT)
      .to_a
    experiment_ids = @experiments.map(&:id)
    @membership_counts = Experimentation::TreatmentGroupMembership
      .joins(:treatment_group)
      .where(treatment_groups: {experiment_id: experiment_ids})
      .group("treatment_groups.experiment_id", :status)
      .count
    @notification_counts = Notification
      .where(experiment_id: experiment_ids)
      .group(:experiment_id, :status)
      .count
  end

  def new
    @creator = SmsReminders::CampaignCreator.new(start_month: Date.current.next_month.strftime("%Y-%m"))
  end

  def preview
    @creator = SmsReminders::CampaignCreator.new(creator_params)
    return render :new, status: :unprocessable_entity unless @creator.valid?

    @planned_experiments = @creator.planned_experiments
    @preview = @creator.preview
    @enabled_facilities = @creator.enabled_facility_count
  end

  def create
    @creator = SmsReminders::CampaignCreator.new(creator_params)
    return render :new, status: :unprocessable_entity unless @creator.valid?

    blocked = @creator.planned_experiments.reject(&:valid?)
    if blocked.any?
      flash.now[:alert] = blocked.map { |e| "#{e.name}: #{e.errors.full_messages.to_sentence}" }.join(". ")
      return render :new, status: :unprocessable_entity
    end

    experiments = @creator.create!(created_by: current_admin)
    flash[:notice] = "Created #{experiments.map(&:name).to_sentence}. SMS will start with the daily run once each month begins."
    redirect_to admin_sms_campaigns_path
  rescue ActiveRecord::RecordInvalid => e
    flash.now[:alert] = "Nothing was created: #{e.message}"
    render :new, status: :unprocessable_entity
  end

  def cancel
    experiment = Experimentation::Experiment.find(params[:id])
    experiment_class = experiment.stale_patients? ? Experimentation::StalePatientExperiment : Experimentation::CurrentPatientExperiment
    experiment_class.find(experiment.id).cancel
    flash[:notice] = "Cancelled #{experiment.name}. Its pending SMS will not be sent."
    redirect_to admin_sms_campaigns_path
  end

  private

  def creator_params
    params.require(:campaign).permit(:cadence, :start_month, :months, :max_patients_per_day, :name_suffix).to_h
  end
end
