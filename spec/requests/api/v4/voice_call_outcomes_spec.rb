require "rails_helper"

RSpec.describe "Voice call outcomes API", type: :request do
  let(:detail) { create(:voice_call_detail, :with_communication) }
  let(:appointment) { detail.appointment }
  let(:secret) { "callback-secret" }
  let(:route) { "/api/v4/voice_call_outcomes" }
  let(:payload) do
    {
      call_request_id: detail.call_request_id,
      call_id: "a3f9c2e17b04",
      status: "completed",
      outcome: "agreed_to_visit",
      disposition: "coming",
      reason: "The patient said they will come tomorrow.",
      suggested_remove_reason: nil,
      safety_flag: false,
      confidence: "high",
      attempts: 1,
      answered_attempts: 1,
      last_attempted_at: "2026-09-15T11:32:10+06:00",
      connected_seconds: 118,
      provider: "openai",
      prompt_version: "bd-overdue-v3"
    }
  end

  def signature(body, key = secret)
    "sha256=" + OpenSSL::HMAC.hexdigest("SHA256", key, body)
  end

  # Mirrors the voice agent's callback request (section 9.2 of its API guide).
  def deliver(body_hash, signature_header: :valid)
    body = body_hash.to_json
    signature_value = signature_header == :valid ? signature(body) : signature_header
    headers = {
      "ACCEPT" => "application/json",
      "CONTENT_TYPE" => "application/json",
      "HTTP_USER_AGENT" => "rtsl-voice-agent/1",
      "HTTP_X_CALL_REQUEST_ID" => body_hash[:call_request_id].to_s
    }
    headers["HTTP_X_SIGNATURE"] = signature_value if signature_value
    post route, params: body, headers: headers
  end

  before do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with("VOICE_AGENT_CALLBACK_SECRET").and_return(secret)
  end

  it "applies the outcome and returns 200" do
    deliver(payload)

    expect(response.status).to eq(200)
    expect(detail.reload).to have_attributes(
      status: "completed",
      voice_agent_call_id: "a3f9c2e17b04",
      disposition: "coming",
      reason: "The patient said they will come tomorrow."
    )
    expect(appointment.reload.agreed_to_visit).to eq(true)
  end

  it "accepts a payload without the optional fields" do
    deliver(payload.except(:prompt_version, :call_id, :disposition, :reason))

    expect(response.status).to eq(200)
  end

  it "stores a removal suggestion for review" do
    deliver(payload.merge(outcome: "remove_from_overdue_list", disposition: "transferred",
      suggested_remove_reason: "transferred_to_another_public_health_facility"))

    expect(response.status).to eq(200)
    expect(detail.reload).to have_attributes(outcome: "removal_suggested", suggested_remove_reason: "public_hospital_transfer")
    expect(appointment.reload).to be_scheduled
  end

  it "returns 200 and ignores a duplicate delivery" do
    deliver(payload)
    deliver(payload.merge(outcome: "remind_to_call_later"))

    expect(response.status).to eq(200)
    expect(detail.reload.outcome).to eq("agreed_to_visit")
    expect(appointment.call_results.count).to eq(1)
  end

  it "returns 404 for an unknown call_request_id" do
    deliver(payload.merge(call_request_id: SecureRandom.uuid))

    expect(response.status).to eq(404)
  end

  it "returns 422 with errors for an invalid payload" do
    deliver(payload.merge(status: "ringing"))

    expect(response.status).to eq(422)
    expect(JSON.parse(response.body)["errors"]).to have_key("status")
    expect(detail.reload).to be_status_requested
  end

  describe "signature verification" do
    it "returns 401 without a signature" do
      deliver(payload, signature_header: nil)

      expect(response.status).to eq(401)
      expect(detail.reload).to be_status_requested
    end

    it "returns 401 for a signature made with another secret" do
      deliver(payload, signature_header: signature(payload.to_json, "wrong-secret"))

      expect(response.status).to eq(401)
      expect(detail.reload).to be_status_requested
    end

    it "returns 401 when the body was changed after signing" do
      deliver(payload.merge(outcome: "remind_to_call_later"), signature_header: signature(payload.to_json))

      expect(response.status).to eq(401)
    end

    it "returns 401 when no callback secret is configured" do
      allow(ENV).to receive(:[]).with("VOICE_AGENT_CALLBACK_SECRET").and_return(nil)

      deliver(payload, signature_header: signature(payload.to_json, ""))

      expect(response.status).to eq(401)
    end
  end
end
