require "rails_helper"

RSpec.describe VoiceAgent::CallWorker do
  let(:appointment) { create(:appointment, scheduled_date: 10.days.ago) }
  let(:notification) do
    create(:notification,
      subject: appointment,
      patient: appointment.patient,
      purpose: "overdue_voice_call",
      status: "scheduled")
  end

  before { Flipper.enable("ai-calling", appointment.facility.region) }

  it "cancels the notification without calling when ai-calling is disabled for the facility" do
    Flipper.disable("ai-calling", appointment.facility.region)
    allow(Messaging::VoiceAgent::Call).to receive(:send_message)

    described_class.new.perform(notification.id)

    expect(Messaging::VoiceAgent::Call).not_to have_received(:send_message)
    expect(notification.reload).to be_status_cancelled
  end

  it "requests the call and marks the notification as sent" do
    communication = create(:communication, communication_type: "ai_voice_call")
    allow(Messaging::VoiceAgent::Call).to receive(:send_message) do |**, &block|
      block.call(communication)
      communication
    end

    described_class.new.perform(notification.id)

    expect(Messaging::VoiceAgent::Call).to have_received(:send_message).with(notification: notification)
    expect(notification.reload).to be_status_sent
    expect(communication.reload.notification).to eq(notification)
  end

  it "skips notifications that are no longer scheduled" do
    notification.status_cancelled!
    allow(Messaging::VoiceAgent::Call).to receive(:send_message)

    described_class.new.perform(notification.id)

    expect(Messaging::VoiceAgent::Call).not_to have_received(:send_message)
  end

  it "cancels the notification when a reference is missing" do
    allow(Messaging::VoiceAgent::Call).to receive(:send_message).and_raise(Messaging::MissingReferenceError.new("no phone"))

    described_class.new.perform(notification.id)

    expect(notification.reload).to be_status_cancelled
  end

  it "cancels the notification when the voice agent rejects the request" do
    allow(Messaging::VoiceAgent::Call).to receive(:send_message)
      .and_raise(Messaging::VoiceAgent::Error.new("bad request", reason: :invalid_request))

    described_class.new.perform(notification.id)

    expect(notification.reload).to be_status_cancelled
  end

  describe "when the voice agent rate-limits the request" do
    let(:rate_limited) { Messaging::VoiceAgent::Error.new("call limit", reason: :rate_limited, retry_after: 3600) }

    before do
      allow(Messaging::VoiceAgent::Call).to receive(:send_message).and_raise(rate_limited)
      allow(described_class).to receive(:perform_in)
    end

    it "retries when the voice agent allows the next call" do
      described_class.new.perform(notification.id)

      expect(described_class).to have_received(:perform_in)
        .with(be_between(3600, 3600 + described_class::RATE_LIMIT_JITTER_SECONDS), notification.id, 1)
      expect(notification.reload).to be_status_scheduled
    end

    it "cancels the notification after too many rate-limited attempts" do
      described_class.new.perform(notification.id, described_class::MAX_RATE_LIMITED_RETRIES)

      expect(described_class).not_to have_received(:perform_in)
      expect(notification.reload).to be_status_cancelled
    end
  end

  it "re-raises other voice agent errors so Sidekiq retries" do
    allow(Messaging::VoiceAgent::Call).to receive(:send_message)
      .and_raise(Messaging::VoiceAgent::Error.new("unavailable", reason: :server_error))

    expect { described_class.new.perform(notification.id) }.to raise_error(Messaging::VoiceAgent::Error)
    expect(notification.reload).to be_status_scheduled
  end
end
