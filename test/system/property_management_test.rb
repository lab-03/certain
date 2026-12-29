require "application_system_test_case"

class PropertyManagementSystemTest < ApplicationSystemTestCase
  setup do
    sign_in @user = users(:family_admin)
    @account = accounts(:property)
  end

  test "owner can open property management tabs and the portfolio" do
    visit account_path(@account, tab: "overview")
    assert_text "Purchase price per m²"
    assert_text "Remaining installments"

    click_on "Installments"
    assert_text "Payment plan"
    fill_in "Total price", with: 500000
    fill_in "Down payment", with: 100000
    fill_in "Number of installments", with: 4
    click_on "Generate schedule"
    assert_text "Installment 1"

    click_on "Rent"
    assert_text "New rent contract"
    fill_in "Tenant name", with: "Salma Adel"
    fill_in "Rent amount", with: 15000
    click_on "Save contract"
    assert_text "Salma Adel"

    click_on "Expenses"
    assert_text "Add expense"
    fill_in "Amount", with: 900
    click_on "Save expense"
    assert_text "Maintenance"

    click_on "Documents"
    assert_text "Documents"

    visit properties_path
    assert_text "Properties"
    assert_text @account.name
  end
end
