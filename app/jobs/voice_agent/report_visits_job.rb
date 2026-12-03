# Tells the voice agent when a called patient came back to a facility, so it can measure
# whether patients who agreed to visit actually did. A visit is the first blood pressure,
# blood sugar or prescription recorded after the call was requested, the same definition
# the experiments framework uses.
class VoiceAgent::ReportVisitsJob < ApplicationJob
  queue_as :default

  LOOKBACK = 60.days
  FATAL_REASONS = %i[unauthorized rate_limited]

  def perform
    return unless VoiceAgent::Feature.enabled_anywhere?

    voice_call_details = VoiceCallDetail.visit_unreported.where("voice_call_details.created_at > ?", LOOKBACK.ago)
    return unless voice_call_details.exists?

    api = Messaging::VoiceAgent::Api.new
    voice_call_details.includes(communication: {notification: :patient}).find_each do |voice_call_detail|
      report(api, voice_call_detail)
    rescue Messaging::VoiceAgent::Error => error
      raise error if FATAL_REASONS.include?(error.reason)

      Rails.logger.info(
        msg: "voice_call_visit_report_error",
        job: self.class.name,
        call_request_id: voice_call_detail.call_request_id,
        error: error.message
      )
    end
  end

  private

  def report(api, voice_call_detail)
    visited_at = first_visit_at(voice_call_detail)
    return unless visited_at

    api.report_visit(voice_call_detail.call_request_id, visited_at: visited_at)
    voice_call_detail.update!(visit_reported_at: Time.current)
    Metrics.increment("voice_call_visits_reported")
  end

  def first_visit_at(voice_call_detail)
    patient = voice_call_detail.patient
    return unless patient

    since = voice_call_detail.created_at
    [
      patient.blood_pressures.where("recorded_at > ?", since).minimum(:recorded_at),
      patient.blood_sugars.where("recorded_at > ?", since).minimum(:recorded_at),
      patient.prescription_drugs.where("device_created_at > ?", since).minimum(:device_created_at)
    ].compact.min
  end
end
