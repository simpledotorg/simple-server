require "rails_helper"

describe Reports::OverdueCalls, {type: :model, reporting_spec: true} do
  def refresh_partitions_between(start_date, end_date = start_date)
    ReportingHelpers.get_refresh_months_between_dates(start_date.to_date, end_date.to_date).each do |refresh_month|
      described_class.partitioned_refresh(refresh_month)
    end
  end

  it "includes result of a diagnosed patient" do
    facility = create(:facility)
    patient = create(:patient, diagnosed_confirmed_at: Date.new(2024, 6, 1))
    user_1 = create(:user, registration_facility: facility)
    appointment_1 = create(:appointment, patient: patient, facility: facility, device_created_at: Date.new(2024, 6, 1), user: user_1)
    create(:call_result, appointment: appointment_1, device_created_at: Date.new(2024, 6, 1), user: user_1)
    refresh_partitions_between(Date.new(2024, 6, 1))
    expect(described_class.where(patient_id: patient.id, month_date: Date.new(2024, 6, 1)).count).to eq(1)
  end

  it "doesn't include results of screened patients" do
    facility = create(:facility)
    patient = create(:patient, :without_medical_history, diagnosed_confirmed_at: nil)
    user_1 = create(:user, registration_facility: facility)
    appointment_1 = create(:appointment, patient: patient, facility: facility, device_created_at: Date.new(2024, 6, 1), user: user_1)
    create(:call_result, appointment: appointment_1, device_created_at: Date.new(2024, 6, 1), user: user_1)
    refresh_partitions_between(Date.new(2024, 6, 1))
    expect(described_class.where(patient_id: patient.id).count).to eq(0)
  end

  describe "#partitioned?" do
    it "returns true" do
      expect(described_class.partitioned?).to be(true)
    end
  end

  describe "#materialized?" do
    it "returns false" do
      expect(described_class.materialized?).to be(false)
    end
  end
end
