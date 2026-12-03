require "rails_helper"

RSpec.describe VoiceAgent::ReconcileCallRequestsJob do
  let(:api) { instance_double(Messaging::VoiceAgent::Api) }
  let(:output) do
    {
      "call_request_id" => detail.call_request_id,
      "status" => "completed",
      "outcome" => "agreed_to_visit",
      "disposition" => "coming",
      "reason" => "Said they will come.",
      "suggested_remove_reason" => nil,
      "safety_flag" => false,
      "confidence" => "high",
      "attempts" => 1,
      "answered_attempts" => 1,
      "last_attempted_at" => "2026-11-20T11:32:10+06:00",
      "connected_seconds" => 95,
      "provider" => "openai",
      "prompt_version" => "v2"
    }
  end
  let!(:detail) { create(:voice_call_detail, :with_communication, created_at: 2.hours.ago) }

  before { allow(Messaging::VoiceAgent::Api).to receive(:new).and_return(api) }

  it "applies the result of call requests the voice agent has finished" do
    allow(api).to receive(:get_call_request).with(detail.call_request_id)
      .and_return({"status" => "done", "call_id" => "a3f9c2e17b04", "output" => output, "callbacks" => []})

    described_class.perform_now

    expect(detail.reload).to have_attributes(status: "completed", outcome: "agreed_to_visit",
      voice_agent_call_id: "a3f9c2e17b04")
    expect(detail.appointment.reload.agreed_to_visit).to eq(true)
  end

  it "applies results even when ai-calling is off, since the patient was really called" do
    Flipper.disable("ai-calling")
    allow(api).to receive(:get_call_request).and_return({"status" => "done", "output" => output})

    described_class.perform_now

    expect(detail.reload).to be_status_completed
  end

  it "ignores fields it does not know" do
    allow(api).to receive(:get_call_request)
      .and_return({"status" => "done", "output" => output.merge("something_new" => 1)})

    described_class.perform_now

    expect(detail.reload).to be_status_completed
  end

  %w[registered queued in_progress].each do |status|
    it "leaves #{status} call requests alone" do
      allow(api).to receive(:get_call_request).and_return({"status" => status})

      described_class.perform_now

      expect(detail.reload).to be_status_requested
    end
  end

  it "does not apply an invalid result" do
    allow(api).to receive(:get_call_request)
      .and_return({"status" => "done", "output" => output.merge("status" => "ringing")})

    described_class.perform_now

    expect(detail.reload).to be_status_requested
  end

  it "skips recent requests, whose results may still arrive by callback" do
    detail.update!(created_at: 10.minutes.ago)
    allow(api).to receive(:get_call_request)

    described_class.perform_now

    expect(api).not_to have_received(:get_call_request)
  end

  it "skips requests that already have a result" do
    detail.update!(status: "completed")
    allow(api).to receive(:get_call_request)

    described_class.perform_now

    expect(api).not_to have_received(:get_call_request)
  end

  it "does not need the voice agent's credentials when there is nothing to reconcile" do
    detail.update!(status: "completed")

    described_class.perform_now

    expect(Messaging::VoiceAgent::Api).not_to have_received(:new)
  end

  it "carries on past a request the voice agent does not know" do
    other = create(:voice_call_detail, :with_communication, created_at: 2.hours.ago)
    allow(api).to receive(:get_call_request).with(detail.call_request_id)
      .and_raise(Messaging::VoiceAgent::Error.new("unknown", reason: :not_found))
    allow(api).to receive(:get_call_request).with(other.call_request_id)
      .and_return({"status" => "done", "output" => output.merge("call_request_id" => other.call_request_id)})

    described_class.perform_now

    expect(other.reload).to be_status_completed
  end

  it "stops when the API key is rejected" do
    allow(api).to receive(:get_call_request)
      .and_raise(Messaging::VoiceAgent::Error.new("forbidden", reason: :unauthorized))

    expect { described_class.perform_now }.to raise_error(Messaging::VoiceAgent::Error)
  end
end
