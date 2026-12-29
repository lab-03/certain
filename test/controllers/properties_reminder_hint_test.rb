require "test_helper"
require Rails.root.join("test/support/web_push_test_helper")

class PropertiesReminderHintTest < ActionDispatch::IntegrationTest
  include WebPushTestHelper

  setup do
    sign_in @user = users(:family_admin)
    @user.update_property_reminder_preferences!(property_reminders_enabled: true)
  end

  test "shows a setup hint when reminders cannot be delivered" do
    WebPush::Client.stubs(:configured?).returns(false)

    get properties_url

    assert_response :success
    assert_match I18n.t("properties.index.reminder_unconfigured"), response.body
    assert_select "a[href=?]", settings_preferences_path
  end

  test "shows a device hint when keys exist but this user has no device" do
    WebPush::Client.stubs(:configured?).returns(true)

    get properties_url

    assert_response :success
    assert_match I18n.t("properties.index.reminder_no_device"), response.body
  end

  test "shows a low-key settings link when payments exist and reminders are off" do
    @user.update_property_reminder_preferences!(property_reminders_enabled: false)
    accounts(:property).property.installments.create!(kind: "one_off", due_date: Date.current, amount: 10_000)

    get properties_url

    assert_response :success
    assert_select "a[href=?]", settings_preferences_path, text: I18n.t("properties.index.reminder_settings_link")
    assert_no_match I18n.t("properties.index.reminder_unconfigured"), response.body
  end

  test "hides the settings link after reminders are enabled" do
    accounts(:property).property.installments.create!(kind: "one_off", due_date: Date.current, amount: 10_000)

    get properties_url

    assert_response :success
    assert_no_match I18n.t("properties.index.reminder_settings_link"), response.body
  end

  test "hides the hint after a device is enabled" do
    WebPush::Client.stubs(:configured?).returns(true)
    register_web_push(user: @user)

    get properties_url

    assert_response :success
    assert_no_match I18n.t("properties.index.reminder_no_device"), response.body
    assert_no_match I18n.t("properties.index.reminder_unconfigured"), response.body
  end
end
