# Shared access rules for the SMS campaign admin screens: power users only,
# behind the :sms_campaigns feature flag.
module Admin::SmsCampaignsFeature
  extend ActiveSupport::Concern

  included do
    before_action :authorize_power_user
    before_action :check_sms_campaigns_enabled
  end

  private

  def authorize_power_user
    authorize { current_admin.power_user? }
  end

  def check_sms_campaigns_enabled
    unless Flipper.enabled?(:sms_campaigns, current_admin)
      flash[:alert] = "This feature is not enabled for your account"
      redirect_to root_path
    end
  end
end
