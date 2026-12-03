require "rails_helper"

RSpec.describe VoiceAgent::Feature do
  let(:facility) { create(:facility) }
  let(:other_facility) { create(:facility) }

  it "is called ai-calling" do
    expect(described_class::NAME).to eq("ai-calling")
  end

  context "when the flag is off" do
    it "is disabled everywhere" do
      expect(described_class.enabled_for?(facility)).to eq(false)
      expect(described_class.enabled_anywhere?).to eq(false)
      expect(described_class.enabled_everywhere?).to eq(false)
      expect(described_class.enabled_region_ids).to be_empty
    end
  end

  context "when the flag is on for a facility" do
    before { Flipper.enable("ai-calling", facility.region) }

    it "is enabled for that facility only" do
      expect(described_class.enabled_for?(facility)).to eq(true)
      expect(described_class.enabled_for?(other_facility)).to eq(false)
      expect(described_class.enabled_anywhere?).to eq(true)
      expect(described_class.enabled_everywhere?).to eq(false)
      expect(described_class.enabled_region_ids).to contain_exactly(facility.region.id)
    end
  end

  context "when the flag is on for everyone" do
    before { Flipper.enable("ai-calling") }

    it "is enabled for every facility" do
      expect(described_class.enabled_for?(facility)).to eq(true)
      expect(described_class.enabled_for?(other_facility)).to eq(true)
      expect(described_class.enabled_anywhere?).to eq(true)
      expect(described_class.enabled_everywhere?).to eq(true)
    end
  end
end
