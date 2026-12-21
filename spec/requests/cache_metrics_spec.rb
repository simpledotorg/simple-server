require "rails_helper"

RSpec.describe "Cache metrics", type: :request do
  it "records each request's cache stats once the action has run" do
    allow(CacheMetrics).to receive(:record)

    get "/api/v3/ping"

    expect(CacheMetrics).to have_received(:record).with(hash_including("controller" => "api/v3/pings", "action" => "show"), anything)
  end
end
