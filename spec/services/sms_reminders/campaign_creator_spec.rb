require "rails_helper"

RSpec.describe SmsReminders::CampaignCreator do
  let(:next_month) { Date.current.next_month.beginning_of_month }

  def creator(**attrs)
    described_class.new({cadence: "missed_visit", start_month: next_month.strftime("%Y-%m"), months: 2, max_patients_per_day: 100}.merge(attrs))
  end

  before do
    # Message keys are checked in the patient locale; give the spec country real keys.
    allow(FacilitySmsSetting).to receive(:patient_locale).and_return("bn-BD")
  end

  describe "validations" do
    it "is valid with the defaults" do
      expect(creator).to be_valid
    end

    it "rejects months in the past" do
      expect(creator(start_month: Date.current.prev_month.strftime("%Y-%m"))).not_to be_valid
    end

    it "rejects an unknown cadence" do
      expect(creator(cadence: "nope")).not_to be_valid
    end

    it "rejects an unparseable month" do
      expect(creator(start_month: "January")).not_to be_valid
    end

    it "rejects too many months" do
      expect(creator(months: 13)).not_to be_valid
    end
  end

  describe "#create!" do
    it "creates one experiment per month, in the same shape as the BD data migrations" do
      experiments = creator.create!

      expect(experiments.size).to eq(2)
      first = experiments.first.reload
      expect(first.experiment_type).to eq("current_patients")
      expect(first.start_time.to_date).to eq(next_month)
      expect(first.end_time.to_date).to eq(next_month.end_of_month)
      expect(first.max_patients_per_day).to eq(100)
      expect(first.filters).to eq("facility_sms_settings" => {"include_diabetes_only" => false})
      expect(first.reminder_templates.order(:remind_on_in_days).pluck(:message, :remind_on_in_days))
        .to eq([["notifications.set03.free", 1], ["notifications.set03.free", 3]])
    end

    it "creates stale patient experiments for the stale cadence" do
      experiment = creator(cadence: "stale", months: 1).create!.first.reload

      expect(experiment.experiment_type).to eq("stale_patients")
      expect(experiment.reminder_templates.order(:remind_on_in_days).pluck(:message, :remind_on_in_days))
        .to eq([["notifications.set02.free", 0], ["notifications.set03.free", 3]])
    end

    it "fails without creating anything if a month overlaps an existing campaign" do
      create(:experiment, experiment_type: "current_patients",
        start_time: next_month.next_month.beginning_of_day, end_time: next_month.next_month.end_of_month)

      expect { creator.create! }.to raise_error(ActiveRecord::RecordInvalid)
      expect(Experimentation::Experiment.count).to eq(1)
    end
  end

  describe "#preview" do
    it "counts eligible patients per facility without saving anything" do
      facility = create(:facility)
      create(:facility_sms_setting, facility: facility, audience: "all")
      patient = create(:patient, age: 40, assigned_facility: facility, registration_facility: facility)
      create(:appointment, patient: patient, facility: facility, status: :scheduled, scheduled_date: Date.current - 1.day)

      result = nil
      expect { result = creator.preview(date: Date.current) }.not_to change { Experimentation::Experiment.with_discarded.count }

      expect(result[:total_eligible]).to eq(1)
      expect(result[:by_facility]).to eq([{district: facility.district, facility: facility.name, patients: 1}])
    end
  end
end
