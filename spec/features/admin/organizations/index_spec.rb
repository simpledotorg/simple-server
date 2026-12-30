require "features_helper"

RSpec.feature "Organization management", type: :feature do
  let!(:owner) { create(:admin, :power_user) }
  let!(:ihmi) { create(:organization, name: "IHMI") }
  let!(:path) { create(:organization, name: "PATH") }
  let!(:facility) { create(:facility) }

  organization_page = AdminPage::Organizations::Index.new

  describe "test organization screen" do
    it "Verify organisation is displayed in ManageOrganisation" do
      sign_in(owner.email_authentication)
      visit admin_organizations_path

      expect(page).to have_content("IHMI")
      expect(page).to have_content("PATH")
    end

    it "Verify owner should be able to delete organisation " do
      sign_in(owner.email_authentication)
      visit admin_organizations_path

      organization_page.click_on_add_organization_button

      AdminPage::Organizations::New.new.create_new_organization("test", "testDescription")
      expect(page).to have_content("Organization was successfully created.")
      organization = Organization.find_by!(name: "Test")
      organization_page.delete_organization("Test")

      expect(page).to have_content("Organization was successfully deleted.")
      expect(page).not_to have_link("Test", exact: true)
      expect(organization.reload).to be_discarded
    end
  end
end
