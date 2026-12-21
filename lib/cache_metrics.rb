# Records a request's cache reads in Prometheus, labelled by controller and
# action like the request timing metrics, so cache misses can be graphed per
# page alongside response times. The counts come from the cache_read
# subscribers in config/initializers/cache_stats.rb.
module CacheMetrics
  extend self

  def record(params, stats)
    return if stats.blank? || params.blank?

    labels = {controller: params["controller"], action: params["action"]}
    Metrics.increment_by("http_request_cache_hits_total", stats[:hits], labels, "Cache reads that hit, per request")
    Metrics.increment_by("http_request_cache_misses_total", stats[:misses], labels, "Cache reads that missed, per request")
  end
end
