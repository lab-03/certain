require "test_helper"
require Rails.root.join("test/support/web_push_test_helper")

class DeliverPropertyRemindersJobTest < ActiveJob::TestCase
  include WebPushTestHelper

  test "delivers a generic property reminder with a longer ttl" do
    user = users(:family_admin)
    user.family.update!(timezone: "Africa/Cairo")
    user.update_property_reminder_preferences!(property_reminders_enabled: true)
    WebPush::Client.stubs(:configured?).returns(true)
    subscription = register_web_push(user: user)
    client = mock
    WebPush::Client.stubs(:new).returns(client)

    travel_to Time.find_zone("Africa/Cairo").local(2026, 6, 10, 8, 15) do
      accounts(:property).property.installments.create!(kind: "one_off", due_date: Date.new(2026, 6, 10), amount: 10_000)
      DeliverPropertyRemindersJob.perform_now
      delivery = PushDelivery.find_by!(subscription: subscription)
      client.expects(:deliver).with do |subscription:, payload:, ttl:|
        subscription.id == delivery.subscription_id &&
          payload[:body] == I18n.t("web_push.notification.property_reminder_body") &&
          payload[:data][:path] == "/accounts/#{accounts(:property).id}?tab=installments" &&
          ttl == Property::Reminders::DELIVERY_TTL.to_i &&
          !payload.to_json.include?("10000") &&
          !payload.to_json.include?("Nour")
      end.returns(:accepted)

      DeliverInsightNotificationJob.perform_now(push_delivery_id: delivery.id)
      assert_equal "accepted", delivery.reload.status
    end
  end
end
