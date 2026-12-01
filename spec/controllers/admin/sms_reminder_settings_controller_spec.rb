require "rails_helper"

RSpec.describe Admin::SmsReminderSettingsController, type: :controller do
  render_views

  let(:power_user) { create(:admin, :power_user) }
  let!(:uhc) { create(:facility, facility_type: "UHC") }
  let!(:other_uhc) { create(:facility, facility_type: "UHC") }

  before { Flipper.enable(:sms_campaigns) }

  context "as a non power user" do
    before { sign_in(create(:admin, :manager).email_authentication) }

    it "is not allowed" do
      get :index
      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to be_present
    end
  end

  context "when the feature flag is off" do
    before do
      Flipper.disable(:sms_campaigns)
      sign_in(power_user.email_authentication)
    end

    it "redirects" do
      get :index
      expect(response).to redirect_to(root_path)
    end
  end

  context "as a power user" do
    before { sign_in(power_user.email_authentication) }

    it "lists UHCs" do
      get :index
      expect(response).to be_successful
      expect(response.body).to include(uhc.name)
    end

    it "saves settings and records who changed them" do
      patch :bulk_update, params: {settings: {uhc.id => {audience: "hypertension_only", available_drugs: "Amlodipine"}}}

      setting = uhc.reload.sms_setting
      expect(setting.audience).to eq("hypertension_only")
      expect(setting.available_drugs).to eq("Amlodipine")
      expect(setting.updated_by_user).to eq(power_user)
      expect(setting.source).to eq("manual")
    end

    it "switches off UHCs not in the upload when asked" do
      create(:facility_sms_setting, facility: other_uhc, audience: "all")

      patch :bulk_update, params: {source: "upload", turn_off_others: "1", settings: {uhc.id => {audience: "all"}}}

      expect(uhc.reload.sms_setting.audience).to eq("all")
      expect(other_uhc.reload.sms_setting.audience).to eq("off")
    end

    it "saves nothing when an audience is invalid" do
      patch :bulk_update, params: {settings: {uhc.id => {audience: "all"}, other_uhc.id => {audience: "everyone"}}}

      expect(FacilitySmsSetting.count).to eq(0)
      expect(flash[:alert]).to be_present
    end

    it "previews an uploaded sheet without saving" do
      file = fixture_file_upload("sms_reminders_drug_stock_sheet.xlsx", "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")

      post :preview_upload, params: {drug_stock_file: file}

      expect(response).to be_successful
      expect(response.body).to include("Not matched")
      expect(FacilitySmsSetting.count).to eq(0)
    end

    it "downloads the standard template with every UHC" do
      get :download_template

      expect(response).to be_successful
      expect(response.media_type).to eq("text/csv")
      rows = CSV.parse(response.body, headers: true)
      expect(rows.map { |row| row["Facility ID"] }).to contain_exactly(uhc.id, other_uhc.id)
    end

    it "previews a filled-in template uploaded as CSV" do
      csv = CSV.generate do |rows|
        rows << SmsReminders::SettingsTemplate::HEADERS
        rows << [uhc.id, uhc.state, uhc.district, uhc.zone, uhc.name, "HTN only", "Amlodipine", ""]
      end
      file = Tempfile.new(["settings", ".csv"])
      file.write(csv)
      file.close

      post :preview_upload, params: {drug_stock_file: Rack::Test::UploadedFile.new(file.path, "text/csv")}

      expect(response).to be_successful
      expect(response.body).to include(uhc.name)
      expect(FacilitySmsSetting.count).to eq(0)
    ensure
      file&.unlink
    end

    it "rejects files that aren't csv or xlsx" do
      txt = Tempfile.new(["sheet", ".txt"])
      txt.write("District,Upazila\n")
      txt.close

      post :preview_upload, params: {drug_stock_file: Rack::Test::UploadedFile.new(txt.path, "text/plain")}

      expect(response).to have_http_status(:bad_request)
    ensure
      txt&.unlink
    end
  end
end
