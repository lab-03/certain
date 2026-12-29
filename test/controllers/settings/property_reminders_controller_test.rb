require "test_helper"

class Settings::PropertyRemindersControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
  end

  test "shows reminder settings without preview features" do
    get settings_preferences_url

    assert_response :success
    assert_select "input[name='user[property_reminders_enabled]']"
    assert_select "input[name='user[property_installment_lead_days]']"
    assert_select "[data-controller='web-push']"
  end

  test "saves reminder toggles and lead times" do
    patch settings_preferences_url, params: {
      user: {
        property_reminders_enabled: "1",
        property_installment_reminders_enabled: "1",
        property_rent_reminders_enabled: "0",
        property_contract_reminders_enabled: "1",
        property_due_date_reminders_enabled: "1",
        property_overdue_reminders_enabled: "0",
        property_installment_lead_days: "5",
        property_rent_lead_days: "2",
        property_contract_lead_days: "45"
      }
    }

    assert_redirected_to settings_preferences_url
    @user.reload
    assert @user.property_reminders_enabled?
    assert @user.property_installment_reminders_enabled?
    assert_not @user.property_rent_reminders_enabled?
    assert @user.property_contract_reminders_enabled?
    assert @user.property_due_date_reminders_enabled?
    assert_not @user.property_overdue_reminders_enabled?
    assert_equal 5, @user.property_installment_lead_days
    assert_equal 2, @user.property_rent_lead_days
    assert_equal 45, @user.property_contract_lead_days
    assert @user.property_reminders_enabled_on
  end

  test "clamps lead times and records a new enablement date after turning reminders back on" do
    @user.update_property_reminder_preferences!(property_reminders_enabled: true)
    original = @user.reload.preferences["property_reminders_enabled_at"]

    patch settings_preferences_url, params: { user: { property_reminders_enabled: "0", property_installment_lead_days: "99" } }
    assert_not @user.reload.property_reminders_enabled?
    assert_equal 30, @user.property_installment_lead_days

    travel 1.day do
      patch settings_preferences_url, params: { user: { property_reminders_enabled: "1" } }
      assert @user.reload.property_reminders_enabled?
      assert_not_equal original, @user.preferences["property_reminders_enabled_at"]
    end
  end
end
