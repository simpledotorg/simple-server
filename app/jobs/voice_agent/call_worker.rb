class VoiceAgent::CallWorker
  include Sidekiq::Worker

  sidekiq_options queue: :default

  # The voice agent limits how often a client may start a call (one every 3 hours per key
  # during the pilot). A rate-limited request is retried when the agent allows it, up to
  # this many times, after which the notification is cancelled.
  MAX_RATE_LIMITED_RETRIES = 24
  # Spreads out retries for notifications that were rate-limited at the same time.
  RATE_LIMIT_JITTER_SECONDS = 10.minutes.to_i

  def perform(notification_id, rate_limited_retries = 0)
    notification = Notification.find(notification_id)
    return unless notification.status_scheduled?
    return cancel(notification, "ai-calling is disabled for the facility", :disabled) if disabled_for?(notification)

    Messaging::VoiceAgent::Call.send_message(notification: notification) do |communication|
      notification.record_communication(communication)
    end
  rescue Messaging::MissingReferenceError => error
    cancel(notification, error.message, :no_reference)
  rescue Messaging::VoiceAgent::Error => error
    case error.reason
    when :invalid_request
      cancel(notification, error.message, :invalid_request)
    when :rate_limited
      retry_later(notification, error, rate_limited_retries)
    else
      raise error
    end
  end

  private

  # Checked when the call is sent, not only when it is scheduled, so turning the flag off
  # also stops calls already queued or waiting out a rate limit. A missing appointment or
  # facility is left to Messaging::VoiceAgent::Call, which reports it as a missing reference.
  def disabled_for?(notification)
    facility = notification.subject.try(:facility)
    facility.present? && !VoiceAgent::Feature.enabled_for?(facility)
  end

  def retry_later(notification, error, rate_limited_retries)
    if rate_limited_retries >= MAX_RATE_LIMITED_RETRIES
      return cancel(notification, error.message, :rate_limited)
    end

    Metrics.increment("voice_calls_rate_limited")
    delay = error.retry_after.to_i + rand(RATE_LIMIT_JITTER_SECONDS)
    self.class.perform_in(delay, notification.id, rate_limited_retries + 1)
  end

  def cancel(notification, message, reason)
    notification.status_cancelled!
    Rails.logger.warn("voice call notification #{notification.id} cancelled. #{message}")
    Metrics.increment("voice_calls_skipped", {reason: reason})
  end
end
