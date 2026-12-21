require "prometheus_exporter/client"
require "prometheus_exporter/middleware"

if Rails.env.production?
  # This reports stats per request like HTTP status and timings, labelled by
  # controller and action. Don't add the request path as a label: every URL
  # would become its own time series, and paths can carry identifiers.
  Rails.application.middleware.unshift PrometheusExporter::Middleware
end
