# The "ai-calling" Flipper flag controls AI voice calls to overdue patients.
#
#   Flipper.enable("ai-calling", facility.region)  # call overdue patients at one facility
#   Flipper.enable("ai-calling")                   # call overdue patients at every facility
#   Flipper.disable("ai-calling")                  # stop all AI calls
#
# While the flag is off for a facility, Simple asks the voice agent to call nobody there,
# including calls already queued in Sidekiq. Results of calls the voice agent has
# already made are still applied, because those patients were really called.
module VoiceAgent::Feature
  NAME = "ai-calling"

  def self.enabled_for?(facility)
    Flipper.enabled?(NAME, facility.region)
  end

  def self.enabled_everywhere?
    Flipper.feature(NAME).boolean_value
  end

  def self.enabled_anywhere?
    !Flipper.feature(NAME).off?
  end

  # IDs of the facility regions the flag is enabled for, one by one.
  def self.enabled_region_ids
    Flipper.feature(NAME).actors_value.filter_map do |flipper_id|
      klass, id = flipper_id.split(";")
      id if klass == Region.name
    end
  end
end
