class Messaging::VoiceAgent::Call < Messaging::Channel
  def self.communication_type
    Communication.communication_types[:ai_voice_call]
  end

  # Unlike SMS, the call happens asynchronously. The voice agent queues the request here
  # and posts the result later to Api::V4::VoiceCallOutcomesController.
  def send_message(notification:, &with_communication_do)
    track_metrics do
      call_request = ::VoiceAgent::CallRequest.new(notification)
      response = Messaging::VoiceAgent::Api.new.create_call_request(call_request.payload)
      log_warnings(call_request.call_request_id, response)
      create_communication(call_request.call_request_id, &with_communication_do)
    end
  end

  private

  def create_communication(call_request_id, &with_communication_do)
    ActiveRecord::Base.transaction do
      VoiceCallDetail.create_with_communication!(call_request_id: call_request_id).tap do |communication|
        with_communication_do&.call(communication)
      end
    end
  end

  # The voice agent queues calls it cannot dial yet (line down, all lines busy, outside
  # the calling window) and says why in warnings.
  def log_warnings(call_request_id, response)
    warnings = response.is_a?(Hash) ? Array(response["warnings"]) : []
    return if warnings.empty?

    Rails.logger.info(
      msg: "voice_call_request_warnings",
      call_request_id: call_request_id,
      status: response["status"],
      warnings: warnings
    )
  end
end
