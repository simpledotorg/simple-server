require "rails_helper"

RSpec.describe Admin::SmsCampaignsController, type: :controller do
  render_views

  let(:power_user) { create(:admin, :power_user) }
  let(:next_month) { Date.current.next_month.strftime("%Y-%m") }
  let(:campaign_params) { {cadence: "missed_visit", start_month: next_month, months: 1, max_patients_per_day: 50} }

  before do
    Flipper.enable(:sms_campaigns)
    allow(FacilitySmsSetting).to receive(:patient_locale).and_return("bn-BD")
  end

  context "as a non power user" do
    before { sign_in(create(:admin, :manager).email_authentication) }

    it "is not allowed" do
      post :create, params: {campaign: campaign_params}

      expect(response).to redirect_to(root_path)
      expect(Experimentation::Experiment.count).to eq(0)
    end
  end

  context "as a power user" do
    before { sign_in(power_user.email_authentication) }

    it "shows campaigns" do
      create(:experiment, name: "Current patients Dec 2026")
      get :index
      expect(response).to be_successful
      expect(response.body).to include("Current patients Dec 2026")
    end

    it "shows the new campaign form" do
      get :new
      expect(response).to be_successful
    end

    it "previews without creating anything" do
      post :preview, params: {campaign: campaign_params}

      expect(response).to be_successful
      expect(response.body).to include("Dry run")
      expect(Experimentation::Experiment.with_discarded.count).to eq(0)
    end

    it "creates campaigns" do
      post :create, params: {campaign: campaign_params}

      expect(response).to redirect_to(admin_sms_campaigns_path)
      experiment = Experimentation::Experiment.last
      expect(experiment.uses_facility_sms_settings?).to be(true)
      expect(experiment.max_patients_per_day).to eq(50)
    end

    it "re-shows the form when the input is invalid" do
      post :create, params: {campaign: campaign_params.merge(months: 0)}

      expect(response).to have_http_status(:unprocessable_entity)
      expect(Experimentation::Experiment.count).to eq(0)
    end

    it "cancels a campaign" do
      experiment = create(:experiment, experiment_type: "current_patients")

      post :cancel, params: {id: experiment.id}

      expect(experiment.reload.discarded?).to be(true)
    end
  end
end
