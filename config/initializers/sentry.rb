Sentry.init do |config|
  config.sample_rate = ENV.fetch("SENTRY_SAMPLE_RATE", 1.0).to_f
  # Performance tracing stays off unless a deployment opts in (e.g. 0.05), since
  # traces include SQL spans and count against the Sentry quota. Leave it unset
  # rather than 0: sentry-ruby 5.4 treats a rate of 0.0 as tracing enabled.
  if ENV["SENTRY_TRACES_SAMPLE_RATE"].present?
    config.traces_sample_rate = ENV["SENTRY_TRACES_SAMPLE_RATE"].to_f
  end
end
