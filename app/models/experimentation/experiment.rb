module Experimentation
  class Experiment < ApplicationRecord
    MONITORING_BUFFER = 15.days.freeze

    has_many :treatment_groups, dependent: :delete_all
    has_many :reminder_templates, through: :treatment_groups
    has_many :treatment_group_memberships, through: :treatment_groups
    has_many :patients, through: :treatment_groups
    has_many :notifications

    validates :name, presence: true, uniqueness: true
    validates :experiment_type, presence: true
    validate :validate_date_range
    validate :one_active_experiment_per_type
    validate :validate_filters

    enum experiment_type: {
      current_patients: "current_patients",
      stale_patients: "stale_patients",
      medication_reminder: "medication_reminder"
    }

    scope :upcoming, -> { where("start_time > ?", Time.current) }
    scope :enrolling, -> { where("start_time <= ? AND end_time >= ?", Time.current, Time.current) }
    scope :monitoring, -> { where("start_time <= ? AND end_time > ?", Time.current, Time.current - MONITORING_BUFFER) }
    scope :completed, -> { where("end_time < ?", Time.current - MONITORING_BUFFER) }
    scope :cancelled, -> { with_discarded.discarded }

    def random_treatment_group
      raise "random treatment group requested for experiment with no treatment groups" unless treatment_groups.any?
      treatment_groups.sample
    end

    def cancel
      discard
      logger.info "Cancelled experiment #{name}."
    end

    # Campaigns created from the dashboard target facilities and patient groups
    # using FacilitySmsSetting instead of a fixed facility list.
    def uses_facility_sms_settings?
      filters.is_a?(Hash) && filters["facility_sms_settings"].is_a?(Hash)
    end

    def include_diabetes_only_patients?
      uses_facility_sms_settings? && filters.dig("facility_sms_settings", "include_diabetes_only") == true
    end

    private

    def one_active_experiment_per_type
      existing_experiments = self.class.default_scoped.where(experiment_type: experiment_type).where.not(id: id)
      any_overlap = existing_experiments.any? { |experiment| overlap?(experiment) }

      errors.add(:state, "you cannot have multiple active experiments of type #{experiment_type}") if any_overlap
    end

    def overlap?(other_experiment)
      !((start_time < other_experiment.start_time && end_time < other_experiment.start_time) ||
        (start_time > other_experiment.end_time && end_time > other_experiment.end_time))
    end

    def validate_date_range
      errors.add(:start_time, "must be present") if start_time.blank?
      errors.add(:end_time, "must be present") if end_time.blank?
      errors.add(:date_range, "start time must precede end time") if start_time.present? && end_time.present? && start_time > end_time
    end

    def validate_filters
      mutually_exclusive_filters(filters["states"])
      mutually_exclusive_filters(filters["blocks"])
      mutually_exclusive_filters(filters["facilities"])

      if (filters.keys - %w[states blocks facilities facility_sms_settings]).present?
        errors.add(:filters, "unsupported filters present")
      end

      if filters.key?("facility_sms_settings") && !filters["facility_sms_settings"].is_a?(Hash)
        errors.add(:filters, "facility_sms_settings must be a hash")
      end
    end

    def mutually_exclusive_filters(filter)
      return unless filter
      if filter["include"] && filter["exclude"]
        errors.add(:filters, "include/exclude are mutually exclusive")
      end
    end
  end
end
