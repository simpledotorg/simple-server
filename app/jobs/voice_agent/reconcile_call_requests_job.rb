# The voice agent gives up on a result callback after 3 attempts a few seconds apart, so a
# short outage on our side would lose the result. This asks the voice agent for every call
# request that is still waiting for a result and applies the ones that are done.
# It runs even when the ai-calling flag is off: these patients were really called.
class VoiceAgent::ReconcileCallRequestsJob < ApplicationJob
  queue_as :default

  # Leave recent requests to the callback.
  MIN_AGE = 1.hour
  LOOKBACK = 14.days
  # Stop the run rather than repeat a request that cannot succeed.
  FATAL_REASONS = %i[unauthorized rate_limited]

  def perform
    voice_call_details = VoiceCallDetail.status_requested.where(created_at: LOOKBACK.ago..MIN_AGE.ago)
    return unless voice_call_details.exists?

    api = Messaging::VoiceAgent::Api.new
    voice_call_details.find_each do |voice_call_detail|
      reconcile(api, voice_call_detail)
    rescue Messaging::VoiceAgent::Error => error
      raise error if FATAL_REASONS.include?(error.reason)

      log(voice_call_detail, "voice_call_reconcile_error", error: error.message)
    end
  end

  private

  def reconcile(api, voice_call_detail)
    response = api.get_call_request(voice_call_detail.call_request_id)
    output = response["output"]
    return unless response["status"] == "done" && output.is_a?(Hash)

    outcome = VoiceAgent::Outcome.new(outcome_attributes(voice_call_detail, response, output))
    unless outcome.valid?
      return log(voice_call_detail, "voice_call_outcome_error", errors: outcome.errors.to_hash)
    end

    result = VoiceAgent::OutcomeApplier.call(voice_call_detail, outcome)
    Metrics.increment("voice_calls_reconciled", {result: result})
  end

  def outcome_attributes(voice_call_detail, response, output)
    output
      .merge("call_request_id" => voice_call_detail.call_request_id, "call_id" => output["call_id"] || response["call_id"])
      .slice(*VoiceAgent::Outcome.attribute_names)
  end

  def log(voice_call_detail, msg, **details)
    Rails.logger.info(msg: msg, job: self.class.name, call_request_id: voice_call_detail.call_request_id, **details)
  end
end
