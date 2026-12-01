require "rails_helper"

RSpec.describe SmsReminders::SettingsTemplate do
  let(:facilities) do
    [
      build(:facility, facility_type: "UHC", state: "Mymensingh", district: "Mymensingh", zone: "Dhobaura", name: "UHC Dhobaura"),
      build(:facility, facility_type: "UHC", state: "Mymensingh", district: "Netrokona", zone: "Madan", name: "UHC Madan"),
      build(:facility, facility_type: "UHC", state: "Khulna", district: "Narail", zone: "Kalia", name: "UHC Kalia")
    ]
  end

  def write_csv(content)
    Tempfile.new(["settings", ".csv"]).tap do |file|
      file.write(content)
      file.close
    end
  end

  def import(content)
    file = write_csv(content)
    SmsReminders::DrugStockSheetImport.call(file.path, facilities: facilities, extension: :csv)
  ensure
    file&.unlink
  end

  it "lists every facility with its current setting" do
    facilities.first.build_sms_setting(audience: "hypertension_only", available_drugs: "Amlodipine")
    rows = CSV.parse(described_class.to_csv(facilities), headers: true)

    expect(rows.headers).to eq(described_class::HEADERS)
    expect(rows.size).to eq(3)
    expect(rows[0].to_h).to include("Facility ID" => facilities[0].id, "Upazila / Block" => "Dhobaura",
      "Send SMS to" => "HTN only", "Drugs in stock" => "Amlodipine")
    expect(rows[1]["Send SMS to"]).to eq("Off")
  end

  it "imports a filled-in template, matching rows on Facility ID" do
    csv = CSV.parse(described_class.to_csv(facilities), headers: true)
    csv[0]["Send SMS to"] = "All"
    csv[1]["Send SMS to"] = "htn only"
    csv[1]["Facility name"] = "Misspelt Madaan" # names don't matter, the ID does
    csv[2]["Send SMS to"] = "DM"

    result = import(csv.to_csv)

    expect(result.errors).to be_empty
    expect(result.unmatched_rows).to be_empty
    expect(result.rows.map { |row| [row.facility, row.proposed_audience] }).to eq([
      [facilities[0], "all"],
      [facilities[1], "hypertension_only"],
      [facilities[2], "diabetes"]
    ])
  end

  it "flags values it doesn't recognise, and treats blanks as Off" do
    csv = CSV.parse(described_class.to_csv(facilities), headers: true)
    csv[0]["Send SMS to"] = "Maybe"
    csv[1]["Send SMS to"] = ""

    rows = import(csv.to_csv).rows

    expect(rows[0].proposed_audience).to eq("off")
    expect(rows[0].needs_review).to be(true)
    expect(rows[1].proposed_audience).to eq("off")
    expect(rows[1].needs_review).to be(false)
  end

  it "handles the byte order mark Excel adds when saving CSV as UTF-8" do
    result = import("﻿" + described_class.to_csv(facilities))

    expect(result.errors).to be_empty
    expect(result.matched_rows.size).to eq(3)
  end

  it "falls back to district and upazila when Facility ID is blank" do
    content = CSV.generate do |csv|
      csv << described_class::HEADERS
      csv << ["", "Khulna", "Narail", "Kalia", "", "HTN", "", ""]
    end

    row = import(content).rows.first

    expect(row.facility).to eq(facilities[2])
    expect(row.proposed_audience).to eq("hypertension")
  end

  describe "FacilitySmsSetting.audience_from_template_value" do
    {
      "Off" => "off", "no" => "off",
      "All" => "all", "YES" => "all",
      "HTN" => "hypertension", "hypertension" => "hypertension",
      "HTN only" => "hypertension_only", "hypertension_only" => "hypertension_only",
      "DM" => "diabetes", "diabetes" => "diabetes",
      "Maybe" => nil, "" => nil
    }.each do |value, expected|
      it "reads #{value.inspect} as #{expected.inspect}" do
        expect(FacilitySmsSetting.audience_from_template_value(value)).to eq(expected)
      end
    end
  end
end
