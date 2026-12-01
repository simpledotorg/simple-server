require "roo"

module SmsReminders
  # Reads an uploaded SMS reminder settings file (.csv or .xlsx) and proposes a
  # FacilitySmsSetting audience for every facility in it. Nothing is saved here:
  # the result is shown to a power user for review, and saved on confirm.
  #
  # Two formats are accepted, detected from the header row:
  #
  # 1. The standard template (SmsReminders::SettingsTemplate), downloaded from the
  #    dashboard pre-filled with every facility:
  #      Facility ID | State / Division | District | Upazila / Block | Facility name |
  #      Send SMS to | Drugs in stock | Notes
  #    Rows are matched on Facility ID; "Send SMS to" is Off / All / HTN / HTN only / DM.
  #
  # 2. NHF's "UHC-wise Drug Stock & SMS Reminder Data Collection" workbook
  #    (one sheet per division, or one combined sheet):
  #   Division | District | Upazila / Facility Name (UHC) | Drug Stock Availability Status |
  #   Available Medicines / Details | Can Send SMS Reminders in <Month>? | Remarks / Notes
  # Header rows and the first column vary per sheet, Division/District cells are
  # merged (blank below the first row), and a "Totally stockout UHCs" list may
  # sit in its own sheet or below the main table.
  class DrugStockSheetImport
    Row = Struct.new(
      :sheet, :row_number, :division, :district, :upazila, :stock_status, :available_drugs,
      :sms_answer, :remarks, :facility, :proposed_audience, :needs_review, :reason,
      keyword_init: true
    ) do
      def matched?
        facility.present?
      end

      def current_audience
        facility&.sms_setting&.audience || FacilitySmsSetting::AUDIENCES[:off]
      end

      def changed?
        matched? && current_audience != proposed_audience
      end
    end

    HEADER_PATTERNS = {
      facility_id: /\Afacility id\z/i,
      division: /\A(state \/ )?division/i,
      district: /\Adistrict/i,
      upazila: /upazila/i,
      stock_status: /drug stock/i,
      available_drugs: /available medicines|drugs in stock/i,
      send_sms_to: /\Asend sms to/i,
      sms_answer: /can send sms/i,
      remarks: /remarks|notes/i
    }.freeze

    STOCKOUT_TITLE = /stock\s*-?\s*out/i

    DISTRICT_ALIASES = {
      "barisal" => "barishal",
      "bogra" => "bogura",
      "chittagong" => "chattogram",
      "comilla" => "cumilla",
      "jessore" => "jashore",
      "chapai nawabganj" => "chapainawabganj",
      "nawabganj" => "chapainawabganj",
      "netrakona" => "netrokona",
      "moulvibazar" => "maulvibazar"
    }.freeze

    attr_reader :rows, :errors

    def self.call(file_path, facilities: default_facilities, extension: :xlsx)
      new(file_path, facilities: facilities, extension: extension).tap(&:call)
    end

    def self.default_facilities
      Facility.where(facility_type: "UHC").includes(:sms_setting)
    end

    def self.normalize(name)
      name.to_s.downcase
        .gsub(/upazila health complex|\buhc\b|\bu\.h\.c\b/, " ")
        .gsub(/[^a-z0-9 ]/, " ")
        .squish
    end

    def self.normalize_district(name)
      normalized = normalize(name)
      DISTRICT_ALIASES.fetch(normalized, normalized)
    end

    def initialize(file_path, facilities: self.class.default_facilities, extension: :xlsx)
      @file_path = file_path
      @facilities = facilities
      @extension = extension.to_sym
      @rows = []
      @errors = []
    end

    def call
      workbook = Roo::Spreadsheet.open(@file_path.to_s, extension: @extension)
      workbook.sheets.each { |sheet_name| read_sheet(sheet_name, workbook.sheet(sheet_name)) }
      @errors << "No facility rows found. Use the standard template, or NHF's drug stock sheet." if rows.empty?
      resolve_duplicates
      self
    rescue => e
      Rails.logger.warn("DrugStockSheetImport failed: #{e.class}: #{e.message}")
      @errors << "Could not read the file as .#{@extension} (#{e.class.name.demodulize})"
      self
    end

    def matched_rows
      rows.select(&:matched?)
    end

    def unmatched_rows
      rows.reject(&:matched?)
    end

    def review_rows
      rows.select(&:needs_review)
    end

    # UHCs we know about that the sheet doesn't mention.
    def facilities_not_in_sheet
      seen = matched_rows.map { |row| row.facility.id }.to_set
      @facilities.reject { |facility| seen.include?(facility.id) }
    end

    private

    def read_sheet(sheet_name, sheet)
      return if sheet.first_row.nil?

      columns = nil
      stockout_section = false
      division = district = nil

      (sheet.first_row..sheet.last_row).each do |row_number|
        cells = sheet.row(row_number).map { |cell| cell.to_s.delete("\uFEFF").strip }
        next if cells.all?(&:blank?)

        # A title row such as "Totally stockout UHCs" starts a stock-out list.
        if cells.count(&:present?) <= 2 && cells.any? { |cell| cell.match?(STOCKOUT_TITLE) }
          stockout_section = true
          columns = nil
          next
        end

        if (header = header_columns(cells))
          columns = header
          stockout_section = false if header.key?(:sms_answer)
          division = district = nil
          next
        end
        next unless columns

        if columns.key?(:send_sms_to)
          read_template_row(sheet_name, row_number, cells, columns)
          next
        end

        upazila = value(cells, columns[:upazila])
        next if upazila.blank?

        division = value(cells, columns[:division]).presence || division
        district = value(cells, columns[:district]).presence || district

        row = Row.new(
          sheet: sheet_name,
          row_number: row_number,
          division: division,
          district: district,
          upazila: upazila,
          stock_status: value(cells, columns[:stock_status]),
          available_drugs: value(cells, columns[:available_drugs]),
          sms_answer: value(cells, columns[:sms_answer]),
          remarks: value(cells, columns[:remarks])
        )

        if stockout_section || !columns.key?(:sms_answer)
          row.proposed_audience = FacilitySmsSetting::AUDIENCES[:off]
          row.needs_review = false
          row.reason = "Listed as totally stocked out"
          row.stock_status = "Out of Stock"
          row.available_drugs = nil
        else
          row.proposed_audience, row.needs_review, row.reason = self.class.propose_audience(row.sms_answer, row.remarks, row.stock_status)
        end

        row.facility = find_facility(district, upazila)
        @rows << row
      end
    end

    # Standard template row: matched on Facility ID (or district + upazila if the ID is blank).
    def read_template_row(sheet_name, row_number, cells, columns)
      facility_id = value(cells, columns[:facility_id])
      district = value(cells, columns[:district])
      upazila = value(cells, columns[:upazila])
      return if facility_id.blank? && upazila.blank?

      answer = value(cells, columns[:send_sms_to])
      audience = FacilitySmsSetting.audience_from_template_value(answer)

      row = Row.new(
        sheet: sheet_name,
        row_number: row_number,
        division: value(cells, columns[:division]),
        district: district,
        upazila: upazila || value(cells, columns[:facility_name]),
        available_drugs: value(cells, columns[:available_drugs]),
        sms_answer: answer,
        remarks: value(cells, columns[:remarks]),
        proposed_audience: audience || FacilitySmsSetting::AUDIENCES[:off],
        needs_review: answer.present? && audience.nil?,
        reason: if answer.blank?
                  "Send SMS to is blank, so Off"
                elsif audience.nil?
                  "Unrecognised \"#{answer}\" — use #{FacilitySmsSetting::TEMPLATE_VALUES.values.join(", ")}"
                else
                  answer
                end
      )
      row.facility = facility_id.present? ? facilities_by_id[facility_id.downcase] : find_facility(district, upazila)
      @rows << row
    end

    def facilities_by_id
      @facilities_by_id ||= @facilities.index_by { |facility| facility.id.to_s.downcase }
    end

    # A header row has the District and Upazila columns (NHF sheet), or the
    # Facility ID and Send SMS to columns (standard template).
    def header_columns(cells)
      found = HEADER_PATTERNS.each_with_object({}) do |(key, pattern), acc|
        index = cells.index { |cell| cell.match?(pattern) && cell.length < 80 }
        acc[key] = index if index
      end
      found[:facility_name] = cells.index { |cell| cell.match?(/\Afacility name\z/i) }
      found.compact!
      standard = found.key?(:facility_id) && found.key?(:send_sms_to)
      nhf = found.key?(:district) && found.key?(:upazila)
      found if standard || nhf
    end

    def value(cells, index)
      index.nil? ? nil : cells[index].to_s.strip.presence
    end

    def facility_index
      @facility_index ||= @facilities.each_with_object(Hash.new { |h, k| h[k] = [] }) do |facility, index|
        district = self.class.normalize_district(facility.district)
        index[[district, self.class.normalize(facility.zone)]] << facility
        name_key = [district, self.class.normalize(facility.name)]
        index[name_key] << facility unless index[name_key].include?(facility)
      end
    end

    def find_facility(district, upazila)
      matches = facility_index[[self.class.normalize_district(district), self.class.normalize(upazila)]]
      matches.uniq.one? ? matches.first : nil
    end

    # The same UHC can appear twice (e.g. in a division sheet and in the stock-out
    # list). The most restrictive answer wins, and the row is flagged for review.
    def resolve_duplicates
      matched_rows.group_by { |row| row.facility.id }.each_value do |duplicates|
        next if duplicates.size < 2

        audiences = duplicates.map(&:proposed_audience).uniq
        next if audiences.one?

        winner = audiences.include?(FacilitySmsSetting::AUDIENCES[:off]) ? FacilitySmsSetting::AUDIENCES[:off] : audiences.first
        duplicates.each do |row|
          row.proposed_audience = winner
          row.needs_review = true
          row.reason = "Listed more than once with different answers (#{audiences.join(", ")}); using #{winner}"
        end
      end
    end

    class << self
      # Returns [audience, needs_review, reason].
      def propose_audience(sms_answer, remarks, stock_status)
        answer = sms_answer.to_s.strip.downcase
        text = normalize_remarks(remarks)
        off = FacilitySmsSetting::AUDIENCES[:off]

        return [off, false, "Out of stock"] if stock_status.to_s.match?(/out\s*of\s*stock/i)
        return [off, false, "Remarks say no SMS"] if text.match?(/\bno sms\b/)

        case answer
        when "yes"
          [audience_from_remarks(text) || FacilitySmsSetting::AUDIENCES[:all], false, remarks.presence || "Yes"]
        when "partial"
          audience = audience_from_remarks(text)
          if audience
            [audience, false, "Partial: #{remarks}"]
          else
            [off, true, "Partial, but remarks don't say which patients — choose an audience"]
          end
        when "no"
          [off, false, "No"]
        when ""
          if text.match?(/sms/)
            [off, true, "SMS answer is blank but remarks mention SMS — choose an audience"]
          else
            [off, false, "No answer"]
          end
        else
          [off, true, "Unrecognised answer \"#{sms_answer}\" — choose an audience"]
        end
      end

      private

      def normalize_remarks(remarks)
        remarks.to_s.downcase
          .gsub(/h\.?\s?t\.?\s?n\.?/, "htn")
          .gsub(/\bd\.\s?m\.?/, "dm")
          .gsub(/diabet\w*/, "dm")
          .gsub(/hypertens\w*/, "htn")
          .gsub(/\s*\+\s*/, "+")
          .squish
      end

      def audience_from_remarks(text)
        htn = text.match?(/htn/)
        dm = text.match?(/\bdm\b|htn\+dm/)

        if htn && dm
          # "HTN & HTN+DM pts" / "HTN pts and HTN+DM pts": hypertensive patients, with or without DM.
          # "HTN & DM pts": both groups.
          text.match?(/htn\+dm/) && !text.match?(/htn (?:&|and) dm\b/) ? FacilitySmsSetting::AUDIENCES[:hypertension] : FacilitySmsSetting::AUDIENCES[:all]
        elsif htn
          FacilitySmsSetting::AUDIENCES[:hypertension_only]
        elsif dm
          FacilitySmsSetting::AUDIENCES[:diabetes]
        end
      end
    end
  end
end
