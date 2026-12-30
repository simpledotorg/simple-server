module AdminPage
  module Protocols
    class Index < ApplicationPage
      ADD_NEW_MEDICATION_LIST = {css: "a.btn-success"}.freeze

      def click_add_new_medication_list
        click(ADD_NEW_MEDICATION_LIST)
      end

      def click_edit_medication_list_link(name)
        within(:xpath, "//div[@id='" + name + "']") do
          find(:css, "a.btn-outline-primary").click
        end
      end

      def select_medication_list(name)
        find(:xpath, "//a[text()='" + name + "']").click
      end
    end
  end
end
