require "csv"

module SmsReminders
  # The standard file business users fill in to set SMS reminders per facility.
  # It is pre-filled with every facility and its current setting; users only
  # change "Send SMS to" (and optionally drugs/notes) and upload it back.
  # Rows are matched on Facility ID, so names and spellings don't matter.
  class SettingsTemplate
    HEADERS = [
      "Facility ID",
      "State / Division",
      "District",
      "Upazila / Block",
      "Facility name",
      "Send SMS to",
      "Drugs in stock",
      "Notes"
    ].freeze

    def self.filename(date = Date.current)
      "sms-reminder-settings-#{date.iso8601}.csv"
    end

    def self.to_csv(facilities)
      CSV.generate(headers: true) do |csv|
        csv << HEADERS
        facilities.each do |facility|
          setting = facility.sms_setting
          csv << [
            facility.id,
            facility.state,
            facility.district,
            facility.zone,
            facility.name,
            FacilitySmsSetting.template_value(setting&.audience),
            setting&.available_drugs,
            setting&.notes
          ]
        end
      end
    end
  end
end
