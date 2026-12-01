FactoryBot.define do
  factory :facility_sms_setting do
    facility
    audience { "all" }
    source { "manual" }
  end
end
