require "rails_helper"

RSpec.describe Messaging::VoiceAgent::Api do
  let(:base_url) { "https://voice-agent.example.com/prod" }
  let(:call_requests_url) { "#{base_url}/api/v1/call_requests" }

  def stub_credentials(url: base_url, api_key: "secret")
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with("VOICE_AGENT_URL").and_return(url)
    allow(ENV).to receive(:[]).with("VOICE_AGENT_API_KEY").and_return(api_key)
  end

  describe "#new" do
    it "raises an error when the voice agent URL is missing" do
      stub_credentials(url: nil)

      expect { described_class.new }
        .to raise_error(Messaging::VoiceAgent::Error, "Error while calling voice agent API: Missing voice agent URL")
    end

    it "raises an error when the voice agent API key is missing" do
      stub_credentials(api_key: nil)

      expect { described_class.new }
        .to raise_error(Messaging::VoiceAgent::Error, "Error while calling voice agent API: Missing voice agent API key")
    end
  end

  describe "#create_call_request" do
    let(:payload) { {call_request_id: "abc-123", facility_name: "Companiganj UHC", appointment_date: "2026-11-05"} }

    before { stub_credentials }

    it "posts the call request as JSON with the API key" do
      request = stub_request(:post, call_requests_url)
        .with(body: payload.to_json, headers: {"Content-Type" => "application/json", "x-api-key" => "secret"})
        .to_return(status: 202, body: {status: "queued", warnings: []}.to_json)

      response = described_class.new.create_call_request(payload)

      expect(request).to have_been_made.once
      expect(response).to include("status" => "queued")
    end

    it "returns the existing output when the call request was already completed" do
      stub_request(:post, call_requests_url)
        .to_return(status: 200, body: {status: "done", output: {outcome: "agreed_to_visit"}}.to_json)

      expect(described_class.new.create_call_request(payload)).to include("status" => "done")
    end

    it "tolerates a trailing slash on the base URL" do
      stub_credentials(url: "#{base_url}/")
      request = stub_request(:post, call_requests_url).to_return(status: 202)

      described_class.new.create_call_request(payload)

      expect(request).to have_been_made.once
    end

    [400, 413, 415, 422].each do |status|
      it "raises an invalid_request error for #{status} responses" do
        stub_request(:post, call_requests_url).to_return(status: status, body: {detail: "bad phone number"}.to_json)

        expect { described_class.new.create_call_request(payload) }.to raise_error(Messaging::VoiceAgent::Error) { |error|
          expect(error.message).to eq(%(Error while calling voice agent API: API returned #{status} with {"detail":"bad phone number"}))
          expect(error.reason).to eq(:invalid_request)
        }
      end
    end

    [401, 403].each do |status|
      it "raises an unauthorized error for #{status} responses" do
        stub_request(:post, call_requests_url).to_return(status: status, body: {message: "Forbidden"}.to_json)

        expect { described_class.new.create_call_request(payload) }.to raise_error(Messaging::VoiceAgent::Error) { |error|
          expect(error.reason).to eq(:unauthorized)
        }
      end
    end

    [409, 500, 502, 503, 504].each do |status|
      it "raises a server_error for #{status} responses" do
        stub_request(:post, call_requests_url).to_return(status: status, body: "")

        expect { described_class.new.create_call_request(payload) }.to raise_error(Messaging::VoiceAgent::Error) { |error|
          expect(error.reason).to eq(:server_error)
        }
      end
    end

    describe "when the call limit is reached" do
      it "raises a rate_limited error using the Retry-After header" do
        stub_request(:post, call_requests_url)
          .to_return(status: 429, headers: {"Retry-After" => "3600"}, body: {detail: "call limit"}.to_json)

        expect { described_class.new.create_call_request(payload) }.to raise_error(Messaging::VoiceAgent::Error) { |error|
          expect(error.reason).to eq(:rate_limited)
          expect(error.retry_after).to eq(3600)
        }
      end

      it "falls back to next_allowed_at in the body" do
        Timecop.freeze do
          stub_request(:post, call_requests_url)
            .to_return(status: 429, body: {next_allowed_at: 2.hours.from_now.iso8601}.to_json)

          expect { described_class.new.create_call_request(payload) }.to raise_error(Messaging::VoiceAgent::Error) { |error|
            expect(error.retry_after).to be_within(1).of(2.hours.to_i)
          }
        end
      end

      it "waits an hour when the voice agent does not say how long" do
        stub_request(:post, call_requests_url).to_return(status: 429, body: {message: "Too Many Requests"}.to_json)

        expect { described_class.new.create_call_request(payload) }.to raise_error(Messaging::VoiceAgent::Error) { |error|
          expect(error.retry_after).to eq(1.hour.to_i)
        }
      end
    end
  end

  describe "#get_call_request" do
    before { stub_credentials }

    it "returns the call request's status and output" do
      stub_request(:get, "#{call_requests_url}/abc-123")
        .with(headers: {"x-api-key" => "secret"})
        .to_return(status: 200, body: {status: "done", output: {outcome: "agreed_to_visit"}}.to_json)

      expect(described_class.new.get_call_request("abc-123")).to eq(
        "status" => "done", "output" => {"outcome" => "agreed_to_visit"}
      )
    end

    it "raises a not_found error for unknown call requests" do
      stub_request(:get, "#{call_requests_url}/abc-123").to_return(status: 404, body: {detail: "unknown"}.to_json)

      expect { described_class.new.get_call_request("abc-123") }.to raise_error(Messaging::VoiceAgent::Error) { |error|
        expect(error.reason).to eq(:not_found)
      }
    end
  end

  describe "#report_visit" do
    before { stub_credentials }

    it "posts the visit time" do
      visited_at = Time.zone.parse("2026-10-20T10:15:00Z")
      request = stub_request(:post, "#{call_requests_url}/abc-123/visit")
        .with(body: {visited_at: visited_at.iso8601}.to_json, headers: {"x-api-key" => "secret"})
        .to_return(status: 200, body: "{}")

      described_class.new.report_visit("abc-123", visited_at: visited_at)

      expect(request).to have_been_made.once
    end
  end
end
