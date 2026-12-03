# frozen_string_literal: true

# Adds additional upazilas to the BD Dec 2026 SMS reminders experiment.
# These upazilas were marked "Yes" in NHF's drug stock spreadsheet but
# were not included in the original migration.
#
# Note: Some upazilas are marked "HTN only" in the spreadsheet:
#   - Rampal, Sreepur, Lohagara
# These are included here but may need separate handling if DM patients
# should be excluded.
class AddUpazilasSmsRemindersBdDec2026 < ActiveRecord::Migration[6.1]
  EXPERIMENT_NAME = "Current patients Dec 2026 - drug stock upazilas"

  # Additional upazilas from NHF spreadsheet marked "Yes"
  # district => upazilas (facilities.district => facilities.zone)
  ADDITIONAL_UPAZILAS = {
    "Joypurhat" => ["Panchbibi"],
    "Naogaon" => ["Mohadevpur", "Shapahar"],
    "Pabna" => ["Faridpur"],
    "Bagerhat" => ["Rampal"],  # HTN only
    "Chuadanga" => ["Alamdanga", "Jibannagar"],
    "Magura" => ["Shalikha", "Sreepur"],  # Sreepur is HTN only
    "Narail" => ["Kalia", "Lohagara"]  # Lohagara is HTN only
  }.freeze

  def up
    return unless CountryConfig.current_country?("Bangladesh") && SimpleServer.env.production?

    experiment = Experimentation::Experiment.find_by(name: EXPERIMENT_NAME)
    return unless experiment

    new_slugs = additional_facility_slugs
    return if new_slugs.empty?

    current_slugs = experiment.filters.dig("facilities", "include") || []
    updated_slugs = (current_slugs + new_slugs).uniq

    experiment.update!(
      filters: {"facilities" => {"include" => updated_slugs}}
    )

    Rails.logger.info "Added #{new_slugs.size} facilities to experiment: #{new_slugs.join(', ')}"
  end

  def down
    return unless CountryConfig.current_country?("Bangladesh") && SimpleServer.env.production?

    # This migration only adds facilities, rollback would need original list
    Rails.logger.warn "Rollback not implemented - manually remove facilities if needed"
  end

  private

  def additional_facility_slugs
    missing = []

    slugs = ADDITIONAL_UPAZILAS.flat_map do |district, upazilas|
      upazilas.flat_map do |upazila|
        facility_slugs = Facility.where(facility_type: "UHC", district: district, zone: upazila).pluck(:slug)
        missing << "#{district}/#{upazila}" if facility_slugs.empty?
        facility_slugs
      end
    end

    if missing.any?
      Rails.logger.warn "No UHC found for: #{missing.join(', ')}"
    end

    slugs.uniq
  end
end
