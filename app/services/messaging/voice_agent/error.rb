class Messaging::VoiceAgent::Error < Messaging::Error
  # reason is one of:
  #   :invalid_request - the voice agent will never accept this request as it is
  #   :rate_limited    - try again after retry_after seconds
  #   :unauthorized    - the API key is missing, wrong or revoked
  #   :not_found       - the voice agent does not know this call request
  #   :server_error    - anything else; safe to retry
  def initialize(message, reason: nil, retry_after: nil)
    @message = "Error while calling voice agent API: #{message}"
    @reason = reason
    @retry_after = retry_after
  end

  attr_reader :message, :reason, :retry_after
end
