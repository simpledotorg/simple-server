require "rails_helper"

RSpec.describe VoiceAgent::Outcome do
  def outcome(overrides = {})
    described_class.new({
      call_request_id: "abc-123",
      call_id: "a3f9c2e17b04",
      status: "completed",
      outcome: "agreed_to_visit",
      disposition: "coming",
      reason: "The patient said they will come on Sunday.",
      suggested_remove_reason: nil,
      safety_flag: false,
      confidence: "high",
      attempts: 2,
      answered_attempts: 1,
      last_attempted_at: "2026-09-15T11:32:10+06:00",
      connected_seconds: 118,
      provider: "openai",
      prompt_version: "bd-overdue-v3"
    }.merge(overrides))
  end

  it "is valid for a completed call" do
    expect(outcome).to be_valid
  end

  it "requires a known status" do
    expect(outcome(status: nil)).not_to be_valid
    expect(outcome(status: "ringing")).not_to be_valid
  end

  it "requires an outcome and a confidence for completed calls" do
    expect(outcome(outcome: nil)).not_to be_valid
    expect(outcome(confidence: nil)).not_to be_valid
    expect(outcome(outcome: "removed_from_overdue_list")).not_to be_valid
    expect(outcome(confidence: "medium")).not_to be_valid
  end

  it "rejects an outcome for calls that did not complete" do
    expect(outcome(status: "unreached", outcome: nil, confidence: nil, disposition: nil)).to be_valid
    expect(outcome(status: "unreached", outcome: "agreed_to_visit")).not_to be_valid
  end

  describe "removal suggestions" do
    it "requires a suggested remove reason" do
      expect(outcome(outcome: "remove_from_overdue_list")).not_to be_valid
      expect(outcome(outcome: "remove_from_overdue_list", suggested_remove_reason: "moved")).to be_valid
    end

    it "only accepts reasons a nurse can confirm from a call" do
      expect(outcome(outcome: "remove_from_overdue_list", suggested_remove_reason: "not_responding")).not_to be_valid
      expect(outcome(outcome: "remove_from_overdue_list", suggested_remove_reason: "other")).not_to be_valid
    end

    it "stores the suggestion as removal_suggested, since nothing is removed automatically" do
      attributes = outcome(outcome: "remove_from_overdue_list", suggested_remove_reason: "dead").detail_attributes

      expect(attributes).to include(outcome: "removal_suggested", suggested_remove_reason: "dead")
    end

    {
      "transferred_to_another_public_health_facility" => "public_hospital_transfer",
      "moved_to_private_practitioner" => "moved_to_private"
    }.each do |voice_agent_reason, simple_reason|
      it "maps the voice agent's #{voice_agent_reason} to Simple's #{simple_reason}" do
        result = outcome(outcome: "remove_from_overdue_list", suggested_remove_reason: voice_agent_reason)

        expect(result).to be_valid
        expect(result.detail_attributes[:suggested_remove_reason]).to eq(simple_reason)
      end
    end

    it "accepts Simple's own remove reason names" do
      expect(outcome(outcome: "remove_from_overdue_list", suggested_remove_reason: "public_hospital_transfer")).to be_valid
    end

    it "accepts a suggested remove reason on a clear refusal, which is snoozed" do
      refusal = outcome(outcome: "remind_to_call_later", disposition: "not_coming",
        suggested_remove_reason: "refused_to_come_back")

      expect(refusal).to be_valid
      expect(refusal.detail_attributes).to include(
        outcome: "remind_to_call_later",
        suggested_remove_reason: "refused_to_come_back"
      )
    end

    it "rejects a suggested remove reason for calls that did not complete" do
      expect(outcome(status: "unreached", outcome: nil, suggested_remove_reason: "moved")).not_to be_valid
    end
  end

  it "requires non-negative integer counters" do
    expect(outcome(attempts: -1)).not_to be_valid
    expect(outcome(answered_attempts: "two")).not_to be_valid
    expect(outcome(connected_seconds: 1.5)).not_to be_valid
  end

  it "requires a parseable last_attempted_at when present" do
    expect(outcome(last_attempted_at: "yesterday-ish")).not_to be_valid
    expect(outcome(last_attempted_at: nil)).to be_valid
  end

  it "limits the length of the free-text fields" do
    expect(outcome(reason: "a" * 1001)).not_to be_valid
    expect(outcome(disposition: "a" * 65)).not_to be_valid
  end

  it "casts safety_flag to a boolean" do
    expect(outcome(safety_flag: "true").safety_flag).to eq(true)
    expect(outcome(safety_flag: nil).safety_flag).to eq(false)
  end

  it "exposes the attributes to store on the voice call detail" do
    expect(outcome.detail_attributes).to include(
      voice_agent_call_id: "a3f9c2e17b04",
      status: "completed",
      outcome: "agreed_to_visit",
      disposition: "coming",
      reason: "The patient said they will come on Sunday.",
      safety_flag: false,
      confidence: "high",
      attempts: 2,
      answered_attempts: 1,
      connected_seconds: 118,
      provider: "openai",
      prompt_version: "bd-overdue-v3"
    )
    expect(outcome.detail_attributes[:last_attempted_at]).to eq(Time.zone.parse("2026-09-15T11:32:10+06:00"))
  end
end
