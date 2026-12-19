module DrRai
  class TitrationIndicator < Indicator
    attr_reader :region

    def datasource(region)
      @region = region
      @source ||= DrRai::Data::Titration.chartable
      @source[region.name]
    end

    def display_name
      "Titrate patients with uncontrolled BP"
    end

    def target_type_frontend
      "percent"
    end

    def numerator_key all: nil
      :titrated_count
    end

    def denominator_key all: nil
      :follow_up_count
    end

    def action_passive
      "titrated"
    end

    def action_active
      "Titrate"
    end

    def goal_subject
      "titrations"
    end

    def unit
      "patients with uncontrolled BP"
    end

    def is_supported?(region)
      @is_supported ||= case CountryConfig.current[:name]
      when "Bangladesh"
        region.path.split(".").include?("nhf")
      when "Ethiopia"
        region.path.split(".").none? { |level| level.include?("non_rtsl") }
      when "Sri Lanka"
        region.path.split(".").include?("sri_lanka_organization")
      when "India"
        true
      else
        false
      end
    end
  end
end
