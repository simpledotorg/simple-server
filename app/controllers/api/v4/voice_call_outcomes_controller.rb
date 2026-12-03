# Receives call results from the RTSL voice agent (section 9.2 of its API guide).
#
# The voice agent signs the raw body with a shared secret and sends it as
# `X-Signature: sha256=<hex HMAC-SHA256>`. It retries network errors, 429 and 5xx
# a few times, so a repeated call_request_id is acknowledged with 200 and ignored.
# Missed results are picked up by VoiceAgent::ReconcileCallRequestsJob.
class Api::V4::VoiceCallOutcomesController < ApplicationController
  SIGNATURE_HEADER = "X-Signature"
  SIGNATURE_PREFIX = "sha256="

  skip_before_action :verify_authenticity_token
  before_action :verify_signature

  def create
    voice_call_detail = VoiceCallDetail.find_by(call_request_id: outcome_params[:call_request_id])
    return head :not_found unless voice_call_detail

    outcome = VoiceAgent::Outcome.new(outcome_params)
    unless outcome.valid?
      log_failure(outcome.errors.to_hash)
      return render json: {errors: outcome.errors.to_hash}, status: :unprocessable_entity
    end

    result = VoiceAgent::OutcomeApplier.call(voice_call_detail, outcome)
    render json: {result: result}, status: :ok
  end

  private

  def verify_signature
    secret = ENV["VOICE_AGENT_CALLBACK_SECRET"]
    signature = request.headers[SIGNATURE_HEADER].to_s

    if secret.blank?
      Rails.logger.error(msg: "voice_call_outcome_error", error: "VOICE_AGENT_CALLBACK_SECRET is not set")
      return head :unauthorized
    end

    expected = SIGNATURE_PREFIX + OpenSSL::HMAC.hexdigest("SHA256", secret, request.raw_post)
    head :unauthorized unless ActiveSupport::SecurityUtils.secure_compare(expected, signature)
  end

  def outcome_params
    params.permit(*VoiceAgent::Outcome.attribute_names).to_h
  end

  def log_failure(errors)
    Rails.logger.info(
      msg: "voice_call_outcome_error",
      controller: self.class.name,
      action: action_name,
      call_request_id: outcome_params[:call_request_id],
      errors: errors
    )
  end
end
