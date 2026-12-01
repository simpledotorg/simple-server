require "rails_helper"

RSpec.describe FacilitySmsSetting, type: :model do
  describe "associations and validations" do
    it { is_expected.to belong_to(:facility) }

    it "allows one setting per facility" do
      facility = create(:facility)
      create(:facility_sms_setting, facility: facility)

      expect(build(:facility_sms_setting, facility: facility)).not_to be_valid
    end
  end

  describe "patient eligibility via the facility_sms_settings experiment filter" do
    def patient_at(facility, hypertension:, diabetes:)
      create(:patient, age: 40, assigned_facility: facility, registration_facility: facility).tap do |patient|
        patient.medical_history.update!(hypertension: hypertension, diabetes: diabetes)
      end
    end

    let(:facility) { create(:facility) }
    let!(:htn_only) { patient_at(facility, hypertension: "yes", diabetes: "no") }
    let!(:htn_and_dm) { patient_at(facility, hypertension: "yes", diabetes: "yes") }
    let!(:dm_only) { patient_at(facility, hypertension: "no", diabetes: "yes") }
    let!(:neither) { patient_at(facility, hypertension: "no", diabetes: "no") }

    def eligible(include_diabetes_only: false)
      Experimentation::NotificationsExperiment.eligible_patients(
        "facility_sms_settings" => {"include_diabetes_only" => include_diabetes_only}
      )
    end

    it "includes nobody at a facility without a setting" do
      expect(eligible).to be_empty
    end

    it "includes nobody at a facility switched off" do
      create(:facility_sms_setting, facility: facility, audience: "off")
      expect(eligible).to be_empty
    end

    it "'all' includes HTN patients, and DM-only patients only when diabetes messages exist" do
      create(:facility_sms_setting, facility: facility, audience: "all")

      expect(eligible).to contain_exactly(htn_only, htn_and_dm)
      expect(eligible(include_diabetes_only: true)).to contain_exactly(htn_only, htn_and_dm, dm_only)
    end

    it "'hypertension' includes HTN patients with or without DM" do
      create(:facility_sms_setting, facility: facility, audience: "hypertension")
      expect(eligible(include_diabetes_only: true)).to contain_exactly(htn_only, htn_and_dm)
    end

    it "'hypertension_only' excludes patients with DM" do
      create(:facility_sms_setting, facility: facility, audience: "hypertension_only")
      expect(eligible(include_diabetes_only: true)).to contain_exactly(htn_only)
    end

    it "'diabetes' includes DM patients, and DM-only patients only when diabetes messages exist" do
      create(:facility_sms_setting, facility: facility, audience: "diabetes")

      expect(eligible).to contain_exactly(htn_and_dm)
      expect(eligible(include_diabetes_only: true)).to contain_exactly(htn_and_dm, dm_only)
    end

    it "doesn't change eligibility for experiments without the filter" do
      expect(Experimentation::NotificationsExperiment.eligible_patients({})).to contain_exactly(htn_only, htn_and_dm)
    end
  end

  describe "running experiments that use facility SMS settings" do
    let(:facility) { create(:facility) }
    let!(:setting) { create(:facility_sms_setting, facility: facility, audience: "all") }
    let(:patient) { create(:patient, age: 40, assigned_facility: facility, registration_facility: facility) }

    it "evicts enrolled patients when their facility is switched off" do
      experiment = create(:experiment, filters: {"facility_sms_settings" => {"include_diabetes_only" => false}})
      create(:treatment_group, experiment: experiment).enroll(patient)

      setting.update!(audience: "off")
      Experimentation::NotificationsExperiment.find(experiment.id).evict_patients

      membership = Experimentation::TreatmentGroupMembership.find_by(patient_id: patient.id)
      expect(membership.status).to eq("evicted")
      expect(membership.status_reason).to eq("facility_sms_disabled")
    end

    it "leaves patients enrolled in experiments that don't use the settings" do
      experiment = create(:experiment)
      create(:treatment_group, experiment: experiment).enroll(patient)

      setting.update!(audience: "off")
      Experimentation::NotificationsExperiment.find(experiment.id).evict_patients

      expect(Experimentation::TreatmentGroupMembership.find_by(patient_id: patient.id).status).to eq("enrolled")
    end
  end

  describe ".diabetes_messages_available?" do
    it "is false when a message has no diabetes variant" do
      expect(described_class.diabetes_messages_available?(["notifications.set03.free"], locale: "bn-BD")).to be(false)
    end

    it "is true when every message has a diabetes variant" do
      I18n.backend.store_translations(:en, notifications: {spec_only: {message: "a", message_diabetes: "b"}})

      expect(described_class.diabetes_messages_available?(["notifications.spec_only.message"], locale: :en)).to be(true)
    end
  end
end
