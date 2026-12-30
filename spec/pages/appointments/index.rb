module AppointmentsPage
  class Index < ApplicationPage
    PAGE_HEADER = {css: "h1.page-header"}.freeze
    FACILITY_DROPDOWN = {css: "#facility-selector"}.freeze
    PAGE_DROPDOWN = {css: "select[name='per_page']"}.freeze
    LIST = {xpath: "//select[@name='facility_id']/option"}.freeze
    DOWNLOAD_LINK = {css: "i.fa-file-excel.mr-2"}.freeze
    # OVERDUE_DAYS={css: "div.card-date"}.freeze
    LAST_INTERACTIONS = {css: "div.card-footer.text-info"}.freeze

    def verify_overdue_landing_page
      assert_present(PAGE_HEADER)
      assert_present(FACILITY_DROPDOWN)
      assert_present(PAGE_DROPDOWN)
    end

    def select_facility_drop_down
      find(:xpath, "//select[@name='facility_id']/following-sibling::button").click
    end

    def select_facility(value)
      within("#facility-selector") do
        select value, from: "facility_id"
      end
    end

    def click_download_link
      page.accept_confirm do
        click_link "Download overdue list"
      end
    end

    def get_overdue_days
      find("div.card-date").text
    end

    def get_last_interaction
      LAST_INTERACTIONS
    end
  end
end
