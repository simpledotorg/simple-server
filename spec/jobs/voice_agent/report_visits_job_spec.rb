require "rails_helper"

RSpec.describe VoiceAgent::ReportVisitsJob do
  let(:api) { instance_double(Messaging::VoiceAgent::Api, report_visit: {}) }
  let!(:detail) { create(:voice_call_detail, :with_communication, status: "completed", created_at: 5.days.ago) }
  let(:patient) { detail.patient }

  before do
    allow(Messaging::VoiceAgent::Api).to receive(:new).and_return(api)
    Flipper.enable("ai-calling")
  end

  it "does not report visits when ai-calling is off" do
    Flipper.disable("ai-calling")
    create(:blood_pressure, patient: patient, recorded_at: 1.day.ago)

    described_class.perform_now

    expect(api).not_to have_received(:report_visit)
  end

  it "reports the first visit after the call was requested" do
    create(:blood_pressure, patient: patient, recorded_at: 10.days.ago)
    first_visit = create(:blood_pressure, patient: patient, recorded_at: 3.days.ago)
    create(:blood_sugar, patient: patient, recorded_at: 1.day.ago)

    described_class.perform_now

    expect(api).to have_received(:report_visit)
      .with(detail.call_request_id, visited_at: be_within(1.second).of(first_visit.recorded_at))
    expect(detail.reload.visit_reported_at).to be_present
  end

  it "counts a blood sugar as a visit" do
    blood_sugar = create(:blood_sugar, patient: patient, recorded_at: 2.days.ago)

    described_class.perform_now

    expect(api).to have_received(:report_visit)
      .with(detail.call_request_id, visited_at: be_within(1.second).of(blood_sugar.recorded_at))
  end

  it "does not report patients who have not come back" do
    described_class.perform_now

    expect(api).not_to have_received(:report_visit)
    expect(detail.reload.visit_reported_at).to be_nil
  end

  it "reports each visit once" do
    create(:blood_pressure, patient: patient, recorded_at: 1.day.ago)

    described_class.perform_now
    described_class.perform_now

    expect(api).to have_received(:report_visit).once
  end

  it "does not report calls that are still waiting for a result" do
    detail.update!(status: "requested")
    create(:blood_pressure, patient: patient, recorded_at: 1.day.ago)

    described_class.perform_now

    expect(api).not_to have_received(:report_visit)
  end

  it "tries again on the next run when the voice agent fails" do
    create(:blood_pressure, patient: patient, recorded_at: 1.day.ago)
    allow(api).to receive(:report_visit).and_raise(Messaging::VoiceAgent::Error.new("down", reason: :server_error))

    described_class.perform_now

    expect(detail.reload.visit_reported_at).to be_nil
  end
end
