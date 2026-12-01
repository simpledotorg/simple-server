require "rails_helper"

RSpec.describe SmsReminders::DrugStockSheetImport do
  let(:fixture) { Rails.root.join("spec/fixtures/files/sms_reminders_drug_stock_sheet.xlsx").to_s }

  def uhc(district, zone)
    build(:facility, facility_type: "UHC", district: district, zone: zone, name: "UHC #{zone}")
  end

  let(:facilities) do
    [
      uhc("Mymensingh", "Dhobaura"),
      uhc("Mymensingh", "Trishal"),
      uhc("Netrokona", "Madan"),
      uhc("Netrokona", "Kendua"),
      uhc("Barishal", "Agailjhara"),
      uhc("Barishal", "Hizla"),
      uhc("Sunamganj", "Chhatak"),
      uhc("Sunamganj", "Derai"),
      uhc("Sylhet", "Companiganj")
    ]
  end

  subject(:import) { described_class.call(fixture, facilities: facilities) }

  def row_for(upazila)
    import.rows.find { |row| row.upazila == upazila }
  end

  it "reads every sheet, finding the header row and first column in each" do
    expect(import.errors).to be_empty
    expect(import.rows.map(&:upazila)).to include("Dhobaura", "Trishal", "Chhatak", "Derai")
  end

  it "fills blank District cells from the row above (merged cells)" do
    expect(row_for("Trishal").district).to eq("Mymensingh")
    expect(row_for("Kendua").district).to eq("Netrokona")
  end

  it "matches UHCs by district and upazila, including district spelling aliases" do
    expect(row_for("Trishal").facility).to eq(facilities[1])
    expect(row_for("Agailjhara").facility).to eq(facilities[4]) # sheet says "Barisal"
  end

  it "reports rows that match no UHC" do
    expect(import.unmatched_rows.map(&:upazila)).to eq(["Nowhere"])
  end

  it "proposes audiences from the SMS answer and remarks" do
    expect(row_for("Trishal").proposed_audience).to eq("hypertension") # "HTN & HTN+DM"
    expect(row_for("Madan").proposed_audience).to eq("hypertension_only") # Yes, "only HTN"
    expect(row_for("Agailjhara").proposed_audience).to eq("all") # "HTN & DM"
    expect(row_for("Chhatak").proposed_audience).to eq("diabetes") # "only DM"
    expect(row_for("Hizla").proposed_audience).to eq("off") # out of stock, even though "Yes"
    expect(row_for("Derai").proposed_audience).to eq("off") # No
  end

  it "proposes off and flags for review when a Partial row doesn't say which patients" do
    row = row_for("Kendua")
    expect(row.proposed_audience).to eq("off")
    expect(row.needs_review).to be(true)
  end

  it "switches off UHCs in a stock-out list, even if listed as Yes elsewhere, and flags them" do
    dhobaura_rows = import.rows.select { |row| row.upazila == "Dhobaura" }
    expect(dhobaura_rows.size).to eq(2)
    expect(dhobaura_rows.map(&:proposed_audience).uniq).to eq(["off"])
    expect(dhobaura_rows.all?(&:needs_review)).to be(true)
  end

  it "lists UHCs that aren't in the sheet" do
    expect(import.facilities_not_in_sheet.map(&:zone)).to eq(["Companiganj"])
  end

  it "returns an error for a file that isn't an xlsx" do
    file = Tempfile.new(["not-a-sheet", ".xlsx"])
    file.write("hello")
    file.close

    expect(described_class.call(file.path, facilities: facilities).errors).to be_present
  ensure
    file&.unlink
  end

  describe ".propose_audience" do
    {
      ["Yes", nil, "Available"] => "all",
      ["Yes", "Send SMS only HTN Pts", "Available"] => "hypertension_only",
      ["Partial", "SMS to be sent only HTN pts (who takes only Amlodipine, Losartan)", "Partial"] => "hypertension_only",
      ["Partial", "SMS to be sent HTN pts and HTN+DM pts (Who take Amlodipine, Losartan, Metformin)", "Available"] => "hypertension",
      ["Partial", "SMS to be sent HTN & D.M Patient Who take Losartan, Gliclazide", "Available"] => "all",
      ["Partial", "SMS to be sent  D.M Patient who take Metformin, Atova,Aspirin", "Available"] => "diabetes",
      ["No", "No SMS", "Partial"] => "off",
      ["Partial", "No SMS", "Partial"] => "off",
      ["Yes", nil, "Out of Stock"] => "off"
    }.each do |(answer, remarks, stock), expected|
      it "maps #{answer.inspect} / #{remarks.inspect} / #{stock.inspect} to #{expected}" do
        expect(described_class.propose_audience(answer, remarks, stock).first).to eq(expected)
      end
    end
  end
end
