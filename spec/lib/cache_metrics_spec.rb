require "rails_helper"

RSpec.describe CacheMetrics do
  describe ".record" do
    it "counts the request's cache hits and misses against its controller and action" do
      labels = {controller: "reports/regions", action: "show"}
      expect(Metrics).to receive(:increment_by).with("http_request_cache_hits_total", 3, labels, anything)
      expect(Metrics).to receive(:increment_by).with("http_request_cache_misses_total", 1, labels, anything)

      described_class.record({"controller" => "reports/regions", "action" => "show"}, {reads: 4, hits: 3, misses: 1, missed_keys: ["key"]})
    end

    it "records nothing when the request didn't read the cache" do
      expect(Metrics).not_to receive(:increment_by)

      described_class.record({"controller" => "reports/regions", "action" => "show"}, nil)
    end
  end
end
