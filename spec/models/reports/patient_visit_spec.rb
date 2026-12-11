require "rails_helper"

RSpec.describe Reports::PatientVisit, {type: :model, reporting_spec: true} do
  describe "Associations" do
    it { should belong_to(:patient) }
  end

  around do |example|
    Timecop.freeze("June 30 2021 5:30 UTC") do # June 30th 23:00 IST time
      example.run
    end
  end

  def refresh_partitions_between(start_date = june_2021[:now], end_date = june_2021[:now])
    ReportingHelpers.get_refresh_months_between_dates(start_date.to_date, end_date.to_date).each do |refresh_month|
      described_class.partitioned_refresh(refresh_month)
    end
  end

  it "does not include deleted visit data" do
    patient = create(:patient, recorded_at: june_2021[:long_ago])
    bp = create(:bp_with_encounter, patient: patient, recorded_at: june_2021[:over_3_months_ago], deleted_at: june_2021[:now])
    bp.encounter.update(deleted_at: june_2021[:now])
    blood_sugar = create(:blood_sugar_with_encounter, patient: patient, recorded_at: june_2021[:over_3_months_ago], deleted_at: june_2021[:now])
    blood_sugar.encounter.update(deleted_at: june_2021[:now])
    _prescription_drug = create(:prescription_drug, patient: patient, recorded_at: june_2021[:over_3_months_ago], deleted_at: june_2021[:now])
    _appointment = create(:appointment, patient: patient, recorded_at: june_2021[:over_3_months_ago], deleted_at: june_2021[:now])

    refresh_partitions_between
    with_reporting_time_zone do
      expect(described_class.find_by(patient_id: patient.id, month_date: june_2021[:now]).visited_at).to be_nil
    end
  end

  describe "visited_facility_ids" do
    it "aggregates all the facilities visited in a given month, but uses only latest encounter" do
      patient = create(:patient, recorded_at: june_2021[:now])
      bp = create(:bp_with_encounter, patient: patient, recorded_at: june_2021[:now] + 1.minute)
      blood_sugar = create(:blood_sugar_with_encounter, patient: patient, recorded_at: june_2021[:now])
      prescription_drug = create(:prescription_drug, patient: patient, recorded_at: june_2021[:now])
      appointment = create(:appointment, patient: patient, recorded_at: june_2021[:now])

      refresh_partitions_between
      with_reporting_time_zone do
        visit = described_class.find_by(patient_id: patient.id, month_date: june_2021[:now])
        expect(visit.visited_facility_ids).to match_array [bp.facility_id, prescription_drug.facility_id, appointment.creation_facility_id]
        expect(visit.visited_facility_ids).not_to include(blood_sugar.facility_id)
      end
    end
  end

  describe "the visit definition" do
    it "considers a BP measurement as a visit" do
      bp = create(:blood_pressure, :with_encounter, recorded_at: june_2021[:now])
      refresh_partitions_between
      with_reporting_time_zone do
        visit = described_class.find_by(patient_id: bp.patient_id, month_date: june_2021[:now])
        expect(visit.encounter_facility_id).to eq bp.facility_id
        expect(visit.visited_at).to eq bp.recorded_at
      end
    end

    it "considers a Blood Sugar measurement as a visit" do
      blood_sugar = create(:blood_sugar, :with_encounter, recorded_at: june_2021[:now])
      refresh_partitions_between
      with_reporting_time_zone do
        visit = described_class.find_by(patient_id: blood_sugar.patient_id, month_date: june_2021[:now])
        expect(visit.encounter_facility_id).to eq blood_sugar.facility_id
        expect(visit.visited_at).to eq blood_sugar.recorded_at
      end
    end

    it "considers a Prescription Drug creation as a visit" do
      prescription_drug = create(:prescription_drug, recorded_at: june_2021[:now])
      refresh_partitions_between
      with_reporting_time_zone do
        visit = described_class.find_by(patient_id: prescription_drug.patient_id, month_date: june_2021[:now])
        expect(visit.visited_at).to eq prescription_drug.recorded_at
      end
    end

    it "considers an Appointment creation as a visit" do
      appointment = create(:appointment, recorded_at: june_2021[:now])
      refresh_partitions_between
      with_reporting_time_zone do
        visit = described_class.find_by(patient_id: appointment.patient_id, month_date: june_2021[:now])
        expect(visit.visited_at).to eq appointment.recorded_at
      end
    end

    it "does not consider Teleconsultation as a visit" do
      create(:teleconsultation, recorded_at: june_2021[:now])
      refresh_partitions_between
      with_reporting_time_zone do
        expect(described_class.find_by(month_date: june_2021[:now]).visited_at).to be_nil
      end
    end

    it "uses the latest visit information for a given month" do
      patient = create(:patient, recorded_at: june_2021[:long_ago])
      bp = create(:blood_pressure, :with_encounter, patient: patient, recorded_at: june_2021[:over_3_months_ago])
      refresh_partitions_between
      with_reporting_time_zone do
        visit = described_class.find_by(patient_id: bp.patient_id, month_date: june_2021[:now])
        expect(visit.encounter_facility_id).to eq bp.facility_id
        expect(visit.visited_at).to eq bp.recorded_at
      end

      blood_sugar = create(:blood_sugar, :with_encounter, patient: patient, recorded_at: june_2021[:under_3_months_ago])
      refresh_partitions_between
      with_reporting_time_zone do
        visit = described_class.find_by(patient_id: blood_sugar.patient_id, month_date: june_2021[:now])
        expect(visit.encounter_facility_id).to eq blood_sugar.facility_id
        expect(visit.visited_at).to eq blood_sugar.recorded_at
      end

      prescription_drug = create(:prescription_drug, patient: patient, recorded_at: june_2021[:now])
      refresh_partitions_between
      with_reporting_time_zone do
        visit = described_class.find_by(patient_id: prescription_drug.patient_id, month_date: june_2021[:now])
        expect(visit.visited_at).to eq prescription_drug.recorded_at
      end
    end
  end

  context "screening" do
    it "does not include screened patients" do
      patient = create(:patient, :without_medical_history, diagnosed_confirmed_at: nil)
      create(:appointment, patient: patient, recorded_at: 1.month.ago)

      refresh_partitions_between(1.month.ago, Date.today)
      expect(described_class.find_by(patient_id: patient.id)).to be_nil
    end

    it "calculates the registration indicators based on the diagnosis date" do
      patient = create(:patient, recorded_at: Date.new(2024, 5, 1), diagnosed_confirmed_at: Date.new(2024, 6, 1))
      create(:appointment, patient: patient, recorded_at: Date.new(2024, 5, 1))
      create(:appointment, patient: patient, recorded_at: Date.new(2024, 6, 1))

      refresh_partitions_between(Date.new(2024, 6, 1), Date.new(2024, 8, 1))
      june_record = described_class.find_by(patient_id: patient.id, month_date: Date.new(2024, 6, 1))
      july_record = described_class.find_by(patient_id: patient.id, month_date: Date.new(2024, 7, 1))
      august_record = described_class.find_by(patient_id: patient.id, month_date: Date.new(2024, 8, 1))
      expect(june_record.patient_recorded_at).to eq(patient.diagnosed_confirmed_at)
      expect(june_record.months_since_registration).to eq(0)
      expect(july_record.months_since_registration).to eq(1)
      expect(august_record.months_since_registration).to eq(2)
      expect(june_record.quarters_since_registration).to eq(0)
      expect(july_record.quarters_since_registration).to eq(1)
      expect(august_record.quarters_since_registration).to eq(1)
    end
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

  describe ".partitioned_refresh" do
    it "buckets visits into months using the reporting time zone" do
      patient = create(:patient, recorded_at: june_2021[:long_ago])
      # Early on June 1st in the reporting time zone, which is still May 31st in UTC
      appointment = create(:appointment, patient: patient, recorded_at: june_2021[:now] + 1.hour)

      refresh_partitions_between(june_2021[:now] - 1.month, june_2021[:now])

      with_reporting_time_zone do
        expect(described_class.find_by(patient_id: patient.id, month_date: june_2021[:now]).visited_at).to eq(appointment.recorded_at)
        expect(described_class.find_by(patient_id: patient.id, month_date: june_2021[:now] - 1.month).visited_at).to be_nil
      end
    end
  end
end
