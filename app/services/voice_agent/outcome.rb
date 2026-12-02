# The call result the voice agent posts back for one call request (section 6 of the
# RTSL Voice Agent API guide). It carries no transcript and no audio.
class VoiceAgent::Outcome
  include ActiveModel::Model
  include ActiveModel::Attributes

  STATUSES = VoiceCallDetail.statuses.keys - %w[requested]
  CONFIDENCES = VoiceCallDetail.confidences.keys
  COUNTERS = %i[attempts answered_attempts connected_seconds]

  # The voice agent's outcome vocabulary, mapped to what Simple stores. The agent never
  # removes anyone: remove_from_overdue_list is only a suggestion for a nurse to confirm.
  OUTCOMES = {
    "agreed_to_visit" => "agreed_to_visit",
    "remind_to_call_later" => "remind_to_call_later",
    "remove_from_overdue_list" => "removal_suggested"
  }

  # The voice agent names two remove reasons differently from CallResult.remove_reasons.
  # Simple's names are accepted too, in case the voice agent switches to them.
  REMOVE_REASON_ALIASES = {
    "transferred_to_another_public_health_facility" => "public_hospital_transfer",
    "moved_to_private_practitioner" => "moved_to_private"
  }
  SUGGESTED_REMOVE_REASONS = VoiceCallDetail::SUGGESTED_REMOVE_REASONS + REMOVE_REASON_ALIASES.keys

  MAX_DISPOSITION_LENGTH = 64
  MAX_REASON_LENGTH = 1000

  attribute :call_request_id, :string
  attribute :call_id, :string
  attribute :status, :string
  attribute :outcome, :string
  attribute :disposition, :string
  attribute :reason, :string
  attribute :suggested_remove_reason, :string
  attribute :safety_flag, :boolean, default: false
  attribute :confidence, :string
  attribute :attempts
  attribute :answered_attempts
  attribute :last_attempted_at
  attribute :connected_seconds
  attribute :provider, :string
  attribute :prompt_version, :string

  validates :call_request_id, presence: true
  validates :status, inclusion: {in: STATUSES}
  validates :outcome, inclusion: {in: OUTCOMES.keys}, if: :completed?
  validates :outcome, absence: true, unless: :completed?
  validates :confidence, inclusion: {in: CONFIDENCES}, if: :completed?
  # A clear refusal comes back as remind_to_call_later with refused_to_come_back, so a reason
  # may accompany any completed call. It is required only when the agent suggests a removal.
  validates :suggested_remove_reason, inclusion: {in: SUGGESTED_REMOVE_REASONS}, allow_nil: true, if: :completed?
  validates :suggested_remove_reason, presence: true, if: :removal_suggested?
  validates :suggested_remove_reason, absence: true, unless: :completed?
  validates :disposition, length: {maximum: MAX_DISPOSITION_LENGTH}
  validates :reason, length: {maximum: MAX_REASON_LENGTH}
  validates(*COUNTERS, numericality: {only_integer: true, greater_than_or_equal_to: 0}, allow_nil: true)
  validate :last_attempted_at_is_a_time

  def safety_flag
    super || false
  end

  def completed?
    status == "completed"
  end

  def removal_suggested?
    completed? && outcome == "remove_from_overdue_list"
  end

  def detail_attributes
    {
      voice_agent_call_id: call_id,
      status: status,
      outcome: OUTCOMES[outcome],
      disposition: disposition,
      reason: reason,
      suggested_remove_reason: simple_remove_reason,
      safety_flag: safety_flag,
      confidence: confidence,
      attempts: attempts,
      answered_attempts: answered_attempts,
      last_attempted_at: parsed_last_attempted_at,
      connected_seconds: connected_seconds,
      provider: provider,
      prompt_version: prompt_version
    }
  end

  private

  def simple_remove_reason
    return if suggested_remove_reason.blank?

    REMOVE_REASON_ALIASES.fetch(suggested_remove_reason, suggested_remove_reason)
  end

  def parsed_last_attempted_at
    return if last_attempted_at.blank?

    Time.zone.iso8601(last_attempted_at.to_s)
  rescue ArgumentError
    nil
  end

  def last_attempted_at_is_a_time
    return if last_attempted_at.blank? || parsed_last_attempted_at

    errors.add(:last_attempted_at, "must be an ISO 8601 timestamp")
  end
end
