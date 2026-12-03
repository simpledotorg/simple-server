# Client for the RTSL voice agent's call request API (v1).
#
# VOICE_AGENT_URL is the API Gateway stage URL, without the /api/v1 suffix,
# for example https://<id>.execute-api.ap-south-1.amazonaws.com/prod
# VOICE_AGENT_API_KEY is the per-client gateway key issued by the voice agent team.
class Messaging::VoiceAgent::Api
  CALL_REQUESTS_PATH = "/api/v1/call_requests"
  OPEN_TIMEOUT_SECONDS = 10
  READ_TIMEOUT_SECONDS = 30
  DEFAULT_RETRY_AFTER_SECONDS = 1.hour.to_i

  INVALID_REQUEST_STATUSES = [400, 413, 415, 422]
  UNAUTHORIZED_STATUSES = [401, 403]

  def initialize
    raise Messaging::VoiceAgent::Error.new("Missing voice agent URL") if base_url.blank?
    raise Messaging::VoiceAgent::Error.new("Missing voice agent API key") if api_key.blank?
  end

  # Registers a patient to call. The voice agent responds with 202 and status
  # queued (or dialing). If this call_request_id already has a completed call, it
  # dials nothing and responds with 200, status done and the existing output.
  def create_call_request(payload)
    post(CALL_REQUESTS_PATH, payload)
  end

  # Returns status (registered, queued, in_progress or done), and output once done.
  def get_call_request(call_request_id)
    get("#{CALL_REQUESTS_PATH}/#{escape(call_request_id)}")
  end

  # Tells the voice agent the patient came back to the facility, so it can measure
  # whether patients who agreed to visit actually did.
  def report_visit(call_request_id, visited_at:)
    post("#{CALL_REQUESTS_PATH}/#{escape(call_request_id)}/visit", {visited_at: visited_at.iso8601})
  end

  private

  def base_url
    ENV["VOICE_AGENT_URL"]
  end

  def api_key
    ENV["VOICE_AGENT_API_KEY"]
  end

  def escape(call_request_id)
    ERB::Util.url_encode(call_request_id)
  end

  def get(path)
    request(Net::HTTP::Get.new(uri(path), headers))
  end

  def post(path, body)
    http_request = Net::HTTP::Post.new(uri(path), headers.merge("Content-Type" => "application/json"))
    http_request.body = body.to_json
    request(http_request)
  end

  def uri(path)
    URI("#{base_url.chomp("/")}#{path}")
  end

  def headers
    {"Accept" => "application/json", "x-api-key" => api_key}
  end

  def request(http_request)
    uri = http_request.uri
    response = Net::HTTP.start(uri.hostname, uri.port,
      use_ssl: uri.scheme == "https",
      open_timeout: OPEN_TIMEOUT_SECONDS,
      read_timeout: READ_TIMEOUT_SECONDS) { |http| http.request(http_request) }

    raise error_for(response) unless response.is_a?(Net::HTTPSuccess)

    parse(response.body)
  end

  def error_for(response)
    status = response.code.to_i
    message = "API returned #{response.code} with #{response.body}"

    if status == 429
      Messaging::VoiceAgent::Error.new(message, reason: :rate_limited, retry_after: retry_after(response))
    elsif INVALID_REQUEST_STATUSES.include?(status)
      Messaging::VoiceAgent::Error.new(message, reason: :invalid_request)
    elsif UNAUTHORIZED_STATUSES.include?(status)
      Messaging::VoiceAgent::Error.new(message, reason: :unauthorized)
    elsif status == 404
      Messaging::VoiceAgent::Error.new(message, reason: :not_found)
    else
      Messaging::VoiceAgent::Error.new(message, reason: :server_error)
    end
  end

  # The call limit is reported in both the Retry-After header (seconds) and the body's
  # next_allowed_at. Gateway rate limits and an exhausted budget may send neither.
  def retry_after(response)
    seconds = response["Retry-After"].to_s
    return seconds.to_i if seconds.match?(/\A\d+\z/)

    body = parse(response.body)
    next_allowed_at = body.is_a?(Hash) ? body["next_allowed_at"] : nil
    next_allowed_at = Time.zone.parse(next_allowed_at.to_s) if next_allowed_at.present?
    return DEFAULT_RETRY_AFTER_SECONDS if next_allowed_at.blank?

    [(next_allowed_at - Time.current).ceil, 0].max
  rescue ArgumentError
    DEFAULT_RETRY_AFTER_SECONDS
  end

  def parse(body)
    return {} if body.blank?

    JSON.parse(body)
  rescue JSON::ParserError
    {}
  end
end
