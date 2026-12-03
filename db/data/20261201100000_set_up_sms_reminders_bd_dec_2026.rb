# frozen_string_literal: true

# Re-enables overdue SMS reminders in Bangladesh, limited to UHCs in upazilas
# that NHF has confirmed have the required drugs in stock.
#
# Cadence follows the last BD campaign (SetupBdh12025SmsSchedule): patients with a
# missed appointment get notifications.set03.free 1 and 3 days after the missed date.
# Stale patients are deliberately not included (they were cancelled in Feb 2025 to
# preserve SMS credit).
#
# Upazilas come from the ticket, cross-checked against NHF's "BHCI UHC-wise Drug
# Stock & SMS Reminder Data Collection" sheet. Madan, Khaliajuri and Kendua were
# listed under Sherpur in the ticket but are Netrokona upazilas (as in the sheet).
#
# PENDING NHF CONFIRMATION (not included below):
#   - Kalia: listed under Meherpur in the ticket, but it is in Narail district.
class SetUpSmsRemindersBdDec2026 < ActiveRecord::Migration[6.1]
  EXPERIMENTS_DATA = %w[Dec].map do |month|
    {
      name: "Current patients #{month} 2026 - drug stock upazilas",
      start_time: "#{month} 2026".to_datetime.beginning_of_month,
      end_time: "#{month} 2026".to_datetime.end_of_month
    }
  end

  # No business cap for this campaign: every eligible patient gets reminders
  # (AlphaSMS sends as long as the wallet has credit). The experiment engine
  # needs an integer, so this is set far above the daily volume in these upazilas.
  MAX_PATIENTS_PER_DAY = 1_000_000

  # district => upazilas (facilities.district => facilities.zone)
  APPROVED_UPAZILAS = {
    "Mymensingh" => ["Dhobaura", "Trishal", "Gaffargaon", "Phulpur"],
    "Sherpur" => ["Sherpur Sadar", "Nakla"],
    "Netrokona" => ["Madan", "Khaliajuri", "Kendua"],
    "Jamalpur" => ["Sarishabari", "Madarganj", "Bakshiganj", "Islampur"],
    "Tangail" => ["Sakhipur", "Dhanbari", "Delduar", "Mirzapur", "Nagarpur", "Basail"],
    "Kishoreganj" => ["Mithamain", "Hossainpur", "Tarail", "Nikli", "Itna", "Karimganj"],
    "Bogura" => ["Adamdighi", "Dhupchanchia"],
    "Natore" => ["Lalpur"],
    "Bagerhat" => ["Chitalmari", "Mongla", "Sarankhola"],
    "Kushtia" => ["Bheramara", "Daulatpur", "Khoksha", "Kumarkhali"],
    "Meherpur" => ["Mujibnagar"]
  }.freeze

  def up
    return unless CountryConfig.current_country?("Bangladesh") && SimpleServer.env.production?

    filters = {"facilities" => {"include" => included_facility_slugs}}

    EXPERIMENTS_DATA.each do |experiment_data|
      ActiveRecord::Base.transaction do
        Experimentation::Experiment.current_patients.create!(
          name: experiment_data[:name],
          start_time: experiment_data[:start_time],
          end_time: experiment_data[:end_time],
          max_patients_per_day: MAX_PATIENTS_PER_DAY,
          filters: filters
        ).tap do |experiment|
          treatment_group = experiment.treatment_groups.create!(description: "cascade_free")
          treatment_group.reminder_templates.create!(message: "notifications.set03.free", remind_on_in_days: 1)
          treatment_group.reminder_templates.create!(message: "notifications.set03.free", remind_on_in_days: 3)
        end
      end
    end
  end

  def down
    return unless CountryConfig.current_country?("Bangladesh") && SimpleServer.env.production?

    EXPERIMENTS_DATA.each do |experiment_data|
      Experimentation::Experiment.current_patients.find_by_name(experiment_data[:name])&.cancel
    end
  end

  private

  # Fails the migration if any approved upazila matches no UHC, so a spelling
  # mismatch with production data can't silently drop an upazila.
  def included_facility_slugs
    missing = []

    slugs = APPROVED_UPAZILAS.flat_map do |district, upazilas|
      upazilas.flat_map do |upazila|
        facility_slugs = Facility.where(facility_type: "UHC", district: district, zone: upazila).pluck(:slug)
        missing << "#{district}/#{upazila}" if facility_slugs.empty?
        facility_slugs
      end
    end

    raise "No UHC found for: #{missing.join(", ")}" if missing.any?

    slugs.uniq
  end
end
