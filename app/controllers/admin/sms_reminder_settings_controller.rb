# Per-UHC SMS reminder settings, edited on screen or imported from NHF's
# drug stock spreadsheet. Used by campaigns created in Admin::SmsCampaignsController.
class Admin::SmsReminderSettingsController < AdminController
  include Admin::SmsCampaignsFeature

  MAX_FILE_SIZE = 5.megabytes
  UPLOAD_EXTENSIONS = %w[.csv .xlsx].freeze

  def index
    @district = params[:district].presence
    @audience = params[:audience].presence
    @districts = facilities_scope.distinct.order(:district).pluck(:district).compact
    @facilities = facilities_scope
      .then { |scope| @district ? scope.where(district: @district) : scope }
      .includes(sms_setting: :updated_by_user)
      .order(:district, :zone, :name)
      .to_a
    @facilities.select! { |facility| audience_of(facility) == @audience } if @audience
    @audience_counts = audience_counts
  end

  # Saves the per-facility table (from the index page or the upload preview).
  def bulk_update
    source = params[:source] == FacilitySmsSetting::SOURCES[:upload] ? :upload : :manual
    changes = FacilitySmsSetting.transaction(requires_new: true) do
      saved = save_settings(settings_params, source: source)
      saved += turn_off_facilities_not_in(settings_params.keys, source: source) if params[:turn_off_others] == "1"
      saved
    end

    flash[:notice] = "Saved. #{changes} UHC#{"s" unless changes == 1} changed."
    redirect_to admin_sms_reminder_settings_path
  rescue ActiveRecord::RecordInvalid, ArgumentError => e
    flash[:alert] = "Nothing was saved: #{e.message}"
    redirect_to admin_sms_reminder_settings_path
  end

  def upload
  end

  # The standard file for business users, pre-filled with every UHC and its
  # current setting. They edit "Send SMS to" and upload it back.
  def download_template
    facilities = facilities_scope.includes(:sms_setting).order(:state, :district, :zone, :name)
    send_data SmsReminders::SettingsTemplate.to_csv(facilities),
      type: "text/csv",
      filename: SmsReminders::SettingsTemplate.filename
  end

  # Parses the uploaded sheet and shows proposed changes. Nothing is saved until
  # the preview form is submitted to bulk_update.
  def preview_upload
    file = params[:drug_stock_file]

    if file.blank?
      flash.now[:alert] = "Please choose the filled-in template (.csv or .xlsx)"
      return render :upload, status: :bad_request
    end

    extension = File.extname(file.original_filename.to_s).downcase
    unless UPLOAD_EXTENSIONS.include?(extension)
      flash.now[:alert] = "Please upload the template as .csv or .xlsx"
      return render :upload, status: :bad_request
    end

    if file.size > MAX_FILE_SIZE
      flash.now[:alert] = "File is too large (max #{MAX_FILE_SIZE / 1.megabyte} MB)"
      return render :upload, status: :bad_request
    end

    @import = SmsReminders::DrugStockSheetImport.call(
      file.path,
      facilities: facilities_scope.includes(:sms_setting),
      extension: extension.delete(".")
    )

    if @import.errors.any?
      flash.now[:alert] = @import.errors.to_sentence
      render :upload, status: :unprocessable_entity
    end
  end

  private

  def facilities_scope
    Facility.where(facility_type: "UHC")
  end

  def audience_of(facility)
    facility.sms_setting&.audience || FacilitySmsSetting::AUDIENCES[:off]
  end

  def audience_counts
    enabled = FacilitySmsSetting.joins(:facility).merge(facilities_scope).group(:audience).count
    enabled.merge("off" => facilities_scope.count - enabled.except("off").values.sum)
  end

  # {facility_id => {"audience" => ..., "available_drugs" => ..., "notes" => ...}}
  def settings_params
    @settings_params ||= begin
      raw = params.fetch(:settings, ActionController::Parameters.new)
      raw.keys.grep(/\A[0-9a-f-]{36}\z/i).each_with_object({}) do |facility_id, settings|
        settings[facility_id] = raw.require(facility_id).permit(:audience, :available_drugs, :notes).to_h
      end
    end
  end

  def save_settings(settings, source:)
    facilities = facilities_scope.where(id: settings.keys).includes(:sms_setting).index_by(&:id)
    changed = 0

    FacilitySmsSetting.transaction do
      settings.each do |facility_id, attrs|
        facility = facilities[facility_id] or next
        setting = facility.sms_setting || facility.build_sms_setting
        setting.assign_attributes(
          audience: attrs["audience"].presence || FacilitySmsSetting::AUDIENCES[:off],
          available_drugs: attrs.key?("available_drugs") ? attrs["available_drugs"].presence : setting.available_drugs,
          notes: attrs.key?("notes") ? attrs["notes"].presence : setting.notes
        )
        next unless setting.new_record? || setting.changed?

        setting.source = source
        setting.updated_by_user = current_admin
        setting.save!
        changed += 1
      end
    end

    changed
  end

  def turn_off_facilities_not_in(facility_ids, source:)
    FacilitySmsSetting.enabled
      .joins(:facility).merge(facilities_scope)
      .where.not(facility_id: facility_ids)
      .update_all(audience: FacilitySmsSetting::AUDIENCES[:off], source: source,
        updated_by_user_id: current_admin.id, updated_at: Time.current)
  end
end
