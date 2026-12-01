module SmsReminders
  # Creates monthly SMS reminder experiments that target facilities and patient
  # groups via FacilitySmsSetting. One experiment is created per month, in the
  # same shape as the hand-written BD data migrations
  # (e.g. db/data/20250121130710_setup_bdh12025_sms_schedule.rb).
  class CampaignCreator
    CADENCES = {
      "missed_visit" => {
        label: "Missed visit — SMS 1 and 3 days after the missed appointment",
        experiment_type: "current_patients",
        name_prefix: "Current patients",
        templates: [
          {message: "notifications.set03.free", remind_on_in_days: 1},
          {message: "notifications.set03.free", remind_on_in_days: 3}
        ]
      },
      "stale" => {
        label: "Not visited in 35–365 days, no upcoming appointment — SMS on enrolment day and 3 days later",
        experiment_type: "stale_patients",
        name_prefix: "Stale patients",
        templates: [
          {message: "notifications.set02.free", remind_on_in_days: 0},
          {message: "notifications.set03.free", remind_on_in_days: 3}
        ]
      }
    }.freeze

    DEFAULT_MAX_PATIENTS_PER_DAY = 5000
    MAX_MONTHS = 12
    PREVIEW_FACILITY_LIMIT = 200

    include ActiveModel::Model

    attr_accessor :cadence, :start_month, :months, :max_patients_per_day, :name_suffix

    validates :cadence, inclusion: {in: CADENCES.keys, message: "must be chosen"}
    validates :start_month, presence: true
    validates :months, numericality: {only_integer: true, greater_than: 0, less_than_or_equal_to: MAX_MONTHS}
    validates :max_patients_per_day, numericality: {only_integer: true, greater_than: 0}
    validate :messages_exist
    validate :start_month_not_in_past
    validate :start_month_parseable

    def initialize(attributes = {})
      super
      self.months = (months.presence || 1).to_i
      self.max_patients_per_day = (max_patients_per_day.presence || DEFAULT_MAX_PATIENTS_PER_DAY).to_i
      self.start_month = parse_month(start_month)
    end

    def cadence_config
      CADENCES.fetch(cadence)
    end

    def message_keys
      cadence_config[:templates].map { |t| t[:message] }.uniq
    end

    def include_diabetes_only?
      FacilitySmsSetting.diabetes_messages_available?(message_keys)
    end

    def filters
      {"facility_sms_settings" => {"include_diabetes_only" => include_diabetes_only?}}
    end

    def month_ranges
      return [] unless start_month
      Array.new(months) do |i|
        month = start_month + i.months
        {month: month, start_time: month.in_time_zone.beginning_of_month, end_time: month.in_time_zone.end_of_month}
      end
    end

    def experiment_name(month)
      ["#{cadence_config[:name_prefix]} #{month.strftime("%b %Y")}", name_suffix.presence || "facility SMS settings"].join(" - ")
    end

    # Unsaved experiments, with validation errors (e.g. an overlapping active experiment).
    def planned_experiments
      month_ranges.map do |range|
        Experimentation::Experiment.new(
          name: experiment_name(range[:month]),
          experiment_type: cadence_config[:experiment_type],
          start_time: range[:start_time],
          end_time: range[:end_time],
          max_patients_per_day: max_patients_per_day,
          filters: filters
        ).tap(&:validate)
      end
    end

    def create!(created_by: nil)
      raise ActiveRecord::RecordInvalid.new(self) unless valid?

      ActiveRecord::Base.transaction(requires_new: true) do
        planned_experiments.map do |experiment|
          experiment.save!
          build_treatment_group(experiment)
          Rails.logger.info("SMS campaign experiment #{experiment.name} created by #{created_by&.id || "unknown"}")
          experiment
        end
      end
    end

    # Dry run for one enrolment day: which patients the first month's experiment
    # would enrol on `date`, grouped by assigned facility. Runs the real eligibility
    # query inside a transaction that is always rolled back.
    def preview(date: Date.current)
      result = nil

      ActiveRecord::Base.transaction(requires_new: true) do
        draft = planned_experiments.first
        draft.name = "#{draft.name} (preview #{SecureRandom.hex(4)})" # avoid clashing with a real campaign's name
        draft.save!(validate: false)
        build_treatment_group(draft)
        experiment = experiment_class.find(draft.id)

        eligible = experiment.eligible_patients(date, experiment.filters)
        patient_ids = eligible.unscope(:select, :order).select("patients.id")

        by_facility = Patient.where(id: patient_ids)
          .joins(:assigned_facility)
          .group("facilities.district", "facilities.name")
          .order(Arel.sql("COUNT(*) DESC"))
          .limit(PREVIEW_FACILITY_LIMIT)
          .count

        total = Patient.where(id: patient_ids).count
        result = {
          date: date,
          total_eligible: total,
          enrolled_after_cap: [total, max_patients_per_day].min,
          messages_per_patient: cadence_config[:templates].size,
          by_facility: by_facility.map { |(district, name), count| {district: district, facility: name, patients: count} }
        }

        raise ActiveRecord::Rollback
      end

      result
    end

    def enabled_facility_count
      FacilitySmsSetting.enabled.count
    end

    private

    def experiment_class
      cadence_config[:experiment_type] == "stale_patients" ? Experimentation::StalePatientExperiment : Experimentation::CurrentPatientExperiment
    end

    def build_treatment_group(experiment)
      treatment_group = experiment.treatment_groups.create!(description: "cascade_free")
      cadence_config[:templates].each do |template|
        treatment_group.reminder_templates.create!(template)
      end
      treatment_group
    end

    def parse_month(value)
      case value
      when Date then value.beginning_of_month
      when Time, ActiveSupport::TimeWithZone then value.to_date.beginning_of_month
      when String then value.present? ? Date.strptime(value, "%Y-%m").beginning_of_month : nil
      end
    rescue ArgumentError
      @unparseable_start_month = true
      nil
    end

    def start_month_parseable
      errors.add(:start_month, "is not a valid month") if @unparseable_start_month
    end

    def messages_exist
      return unless CADENCES.key?(cadence)

      missing = message_keys.reject { |key| FacilitySmsSetting.translation_present?(key) }
      errors.add(:cadence, "uses messages with no #{FacilitySmsSetting.patient_locale} text: #{missing.join(", ")}") if missing.any?
    end

    def start_month_not_in_past
      return unless start_month
      errors.add(:start_month, "can't be before the current month") if start_month < Date.current.beginning_of_month
    end
  end
end
