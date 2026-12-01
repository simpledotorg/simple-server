# Per-facility switch for SMS reminder campaigns that opt in with the
# "facility_sms_settings" experiment filter. A facility without a row is
# treated as "off", so new facilities never receive reminders by accident.
class FacilitySmsSetting < ApplicationRecord
  AUDIENCES = {
    off: "off",
    all: "all",
    hypertension: "hypertension",
    hypertension_only: "hypertension_only",
    diabetes: "diabetes"
  }.freeze

  AUDIENCE_LABELS = {
    "off" => "Off — no SMS",
    "all" => "All patients (HTN and/or DM)",
    "hypertension" => "HTN patients (incl. HTN+DM)",
    "hypertension_only" => "HTN-only patients (no DM)",
    "diabetes" => "DM patients (incl. HTN+DM)"
  }.freeze

  # Values users type in the "Send SMS to" column of the standard template.
  TEMPLATE_VALUES = {
    "off" => "Off",
    "all" => "All",
    "hypertension" => "HTN",
    "hypertension_only" => "HTN only",
    "diabetes" => "DM"
  }.freeze

  TEMPLATE_SYNONYMS = {
    "no" => "off", "none" => "off", "0" => "off",
    "yes" => "all", "htn and dm" => "all", "htn dm" => "all",
    "htn incl dm" => "hypertension", "htn htn dm" => "hypertension",
    "htn without dm" => "hypertension_only",
    "dm only" => "diabetes"
  }.freeze

  SOURCES = {manual: "manual", upload: "upload"}.freeze

  belongs_to :facility
  belongs_to :updated_by_user, class_name: "User", optional: true

  enum audience: AUDIENCES, _prefix: true
  enum source: SOURCES, _prefix: true

  validates :facility_id, uniqueness: true

  scope :enabled, -> { where.not(audience: AUDIENCES[:off]) }

  # SQL condition on patients joined to medical_histories and facility_sms_settings.
  #
  # Patients with diabetes but no hypertension ("DM-only") only qualify when
  # include_diabetes_only is true, i.e. when every reminder message in the
  # campaign has a diabetes variant. Otherwise they would receive a message
  # about blood pressure medicine.
  def self.audience_condition_sql(include_diabetes_only:)
    htn = "medical_histories.hypertension = 'yes'"
    dm = "medical_histories.diabetes = 'yes'"
    no_dm = "medical_histories.diabetes IS DISTINCT FROM 'yes'"
    all_condition = include_diabetes_only ? "(#{htn} OR #{dm})" : htn
    diabetes_condition = include_diabetes_only ? dm : "(#{dm} AND #{htn})"

    <<~SQL.squish
      (
        (facility_sms_settings.audience = 'all' AND #{all_condition})
        OR (facility_sms_settings.audience = 'hypertension' AND #{htn})
        OR (facility_sms_settings.audience = 'hypertension_only' AND #{htn} AND #{no_dm})
        OR (facility_sms_settings.audience = 'diabetes' AND #{diabetes_condition})
      )
    SQL
  end

  def self.diabetes_only?(medical_history)
    medical_history&.diabetes_yes? && !medical_history&.hypertension_yes?
  end

  def self.diabetes_message_key(message_key)
    "#{message_key}_diabetes"
  end

  # The locale patients' SMS are sent in (see Facility#locale), e.g. "bn-BD".
  def self.patient_locale
    Facility::LOCALE_MAP.dig(CountryConfig.current[:name].to_s.downcase, "default") || Facility::LOCALE_MAP["default"]
  end

  # True if every message key has a "<key>_diabetes" translation in the patient locale.
  def self.diabetes_messages_available?(message_keys, locale: patient_locale)
    message_keys.present? && message_keys.all? { |key| translation_present?(diabetes_message_key(key), locale: locale) }
  end

  def self.translation_present?(key, locale: patient_locale)
    translation = I18n.t(key, locale: locale, fallback: false, default: "")
    translation.is_a?(String) && translation.present?
  end

  # "HTN only" / "hypertension_only" / "yes" ... => audience, or nil if unrecognised.
  def self.audience_from_template_value(value)
    normalized = value.to_s.downcase.gsub(/[^a-z0-9]+/, " ").squish
    return nil if normalized.empty?

    by_label = TEMPLATE_VALUES.find { |_, label| label.downcase == normalized }&.first
    by_key = AUDIENCES.values.find { |audience| audience.tr("_", " ") == normalized }
    by_label || by_key || TEMPLATE_SYNONYMS[normalized]
  end

  def self.template_value(audience)
    TEMPLATE_VALUES.fetch(audience.to_s, TEMPLATE_VALUES["off"])
  end

  def self.audience_label(audience)
    AUDIENCE_LABELS.fetch(audience.to_s, audience.to_s)
  end
end
