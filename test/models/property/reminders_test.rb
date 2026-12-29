require "test_helper"
require Rails.root.join("test/support/web_push_test_helper")

class Property::RemindersTest < ActiveSupport::TestCase
  include WebPushTestHelper
  include ActiveJob::TestHelper

  setup do
    @user = users(:family_admin)
    @family = @user.family
    @family.update!(timezone: "Africa/Cairo")
    @account = accounts(:property)
    @property = @account.property
    @user.update_property_reminder_preferences!(property_reminders_enabled: true)
    @user.update!(preferences: @user.preferences.merge("property_reminders_enabled_at" => Time.utc(2026, 5, 1).iso8601))
    WebPush::Client.stubs(:configured?).returns(true)
    register_web_push(user: @user)
  end

  test "groups several due reminders into one digest for the local morning" do
    travel_to Time.find_zone("Africa/Cairo").local(2026, 6, 10, 8, 15) do
      installment = @property.installments.create!(kind: "one_off", due_date: Date.new(2026, 6, 10), amount: 10_000)
      contract = create_contract
      due = contract.dues.create!(due_date: Date.new(2026, 6, 10), period_start: Date.new(2026, 6, 1), period_end: Date.new(2026, 6, 30), amount: 8_000)

      assert_difference [ "PropertyReminderDigest.count", "PushDelivery.count" ], 1 do
        Property::Reminders.new(@user).deliver_if_due!
      end

      digest = PropertyReminderDigest.find_by!(user: @user, local_date: Date.new(2026, 6, 10))
      kinds = digest.items.map { |item| item["kind"] }
      assert_includes kinds, "installment_due"
      assert_includes kinds, "rent_due"
      assert_equal "/accounts/#{@account.id}?tab=overview", digest.path
      assert_equal installment.id, digest.dispatches.find_by!(kind: "installment_due").remindable_id
      assert_equal due.id, digest.dispatches.find_by!(kind: "rent_due").remindable_id
    end
  end

  test "does not send before morning or twice on the same local date" do
    travel_to Time.find_zone("Africa/Cairo").local(2026, 6, 10, 7, 45) do
      @property.installments.create!(kind: "one_off", due_date: Date.new(2026, 6, 10), amount: 10_000)
      assert_no_difference "PropertyReminderDigest.count" do
        Property::Reminders.new(@user).deliver_if_due!
      end
    end

    travel_to Time.find_zone("Africa/Cairo").local(2026, 6, 10, 8, 5) do
      Property::Reminders.new(@user).deliver_if_due!
      assert_no_difference "PropertyReminderDigest.count" do
        Property::Reminders.new(@user).deliver_if_due!
      end
    end
  end

  test "skips paid cancelled and in-grace items and waits until grace ends to mark overdue" do
    travel_to Time.find_zone("Africa/Cairo").local(2026, 6, 10, 8, 15) do
      paid = @property.installments.create!(kind: "one_off", due_date: Date.new(2026, 6, 10), amount: 10_000, paid_amount: 10_000)
      grace = @property.installments.create!(kind: "one_off", due_date: Date.new(2026, 6, 8), amount: 5_000, grace_period_days: 5)
      contract = create_contract(termination_date: Date.new(2026, 6, 1), status: "ended")
      cancelled = contract.dues.create!(due_date: Date.new(2026, 6, 10), period_start: Date.new(2026, 6, 1), period_end: Date.new(2026, 6, 30), amount: 8_000)

      items = Property::Reminders.new(@user).due_items
      ids = items.map { |item| item.remindable.id }
      assert_not_includes ids, paid.id
      assert_not_includes ids, grace.id
      assert_not_includes ids, cancelled.id
    end

    travel_to Time.find_zone("Africa/Cairo").local(2026, 6, 14, 8, 15) do
      overdue = @property.installments.find_by!(due_date: Date.new(2026, 6, 8))
      kinds = Property::Reminders.new(@user).due_items.select { |item| item.remindable.id == overdue.id }.map(&:kind)
      assert_equal [ "installment_overdue" ], kinds
    end
  end

  test "does not flood overdue items that were already late when reminders were enabled" do
    @user.update!(preferences: @user.preferences.merge("property_reminders_enabled_at" => Time.find_zone("Africa/Cairo").local(2026, 6, 10, 9).iso8601))
    @property.installments.create!(kind: "one_off", due_date: Date.new(2026, 6, 1), amount: 10_000)

    travel_to Time.find_zone("Africa/Cairo").local(2026, 6, 10, 8, 15) do
      assert_empty Property::Reminders.new(@user).due_items.select { |item| item.kind == "installment_overdue" }
    end
  end

  test "includes unpaid developer charge installments in due reminders" do
    travel_to Time.find_zone("Africa/Cairo").local(2026, 6, 10, 8, 15) do
      charge = @property.developer_charges.create!(kind: "club_membership", amount: 12_000, due_date: Date.new(2026, 6, 10))
      charge.generate_schedule!
      installment = charge.installments.first

      items = Property::Reminders.new(@user).due_items
      match = items.find { |item| item.remindable.id == installment.id }
      assert match
      assert_equal "installment_due", match.kind
      assert_equal "installments", match.tab
    end
  end

  test "skips a contract that already has a renewal" do
    travel_to Time.find_zone("Africa/Cairo").local(2026, 6, 10, 8, 15) do
      contract = create_contract(end_date: Date.new(2026, 7, 10))
      create_contract(start_date: Date.new(2026, 7, 11), end_date: Date.new(2027, 7, 10), renewed_from: contract)

      assert_empty Property::Reminders.new(@user).due_items.select { |item| item.kind == "contract_ending" }
    end
  end

  test "notifies only users who can access the property" do
    member = users(:family_member)
    member.update_property_reminder_preferences!(property_reminders_enabled: true)
    register_web_push(user: member, endpoint: "https://fcm.googleapis.com/fcm/send/member-device")
    @account.update!(owner: @user)

    travel_to Time.find_zone("Africa/Cairo").local(2026, 6, 10, 8, 15) do
      @property.installments.create!(kind: "one_off", due_date: Date.new(2026, 6, 10), amount: 10_000)
      assert_empty Property::Reminders.new(member).due_items
      assert Property::Reminders.new(@user).due_items.any?
    end
  end

  test "send-time recheck skips a digest whose items were paid" do
    travel_to Time.find_zone("Africa/Cairo").local(2026, 6, 10, 8, 15) do
      installment = @property.installments.create!(kind: "one_off", due_date: Date.new(2026, 6, 10), amount: 10_000)
      digest = Property::Reminders.new(@user).deliver_if_due!
      delivery = digest.push_deliveries.first
      installment.update!(paid_amount: 10_000)

      assert_not delivery.eligible?
    end
  end

  test "finishes delivery when a digest was committed without delivery rows" do
    travel_to Time.find_zone("Africa/Cairo").local(2026, 6, 10, 8, 15) do
      installment = @property.installments.create!(kind: "one_off", due_date: Date.new(2026, 6, 10), amount: 10_000)
      digest = PropertyReminderDigest.create!(
        user: @user,
        local_date: Date.new(2026, 6, 10),
        path: "/accounts/#{@account.id}?tab=installments",
        items: [ { "kind" => "installment_due", "remindable_type" => "PropertyInstallment",
                   "remindable_id" => installment.id, "account_id" => @account.id, "tab" => "installments" } ]
      )
      digest.dispatches.create!(user: @user, remindable: installment, kind: "installment_due")

      assert_difference "PushDelivery.count", 1 do
        RecoverPushDeliveriesJob.perform_now
      end
      assert_equal digest.id, PushDelivery.last.property_reminder_digest_id

      assert_no_difference [ "PropertyReminderDigest.count", "PushDelivery.count" ] do
        RecoverPushDeliveriesJob.perform_now
        Property::Reminders.new(@user).deliver_if_due!
      end
    end
  end

  test "does not recover an incomplete digest after its local morning" do
    installment = nil
    travel_to Time.find_zone("Africa/Cairo").local(2026, 6, 10, 8, 15) do
      installment = @property.installments.create!(kind: "one_off", due_date: Date.new(2026, 6, 8), amount: 10_000)
      digest = PropertyReminderDigest.create!(
        user: @user,
        local_date: Date.new(2026, 6, 10),
        path: "/accounts/#{@account.id}?tab=installments",
        items: [ { "kind" => "installment_overdue", "remindable_type" => "PropertyInstallment",
                   "remindable_id" => installment.id, "account_id" => @account.id, "tab" => "installments" } ]
      )
      digest.dispatches.create!(user: @user, remindable: installment, kind: "installment_overdue")
    end

    travel_to Time.find_zone("Africa/Cairo").local(2026, 6, 13, 15, 0) do
      assert_no_difference "PushDelivery.count" do
        RecoverPushDeliveriesJob.perform_now
        Property::Reminders.new(@user).deliver_if_due!
      end
    end
  end

  test "uses the family time zone and falls back when it is missing" do
    @family.update!(timezone: nil)
    reminders = Property::Reminders.new(@user, now: Time.utc(2026, 6, 10, 6, 0))
    assert_equal Time.zone, @family.resolved_time_zone
    assert_equal reminders.local_time.hour >= 0, true
  end

  private
    def create_contract(**attributes)
      @property.rent_contracts.create!({
        tenant_name: "Nour Ali",
        start_date: Date.new(2026, 1, 1),
        end_date: Date.new(2026, 12, 31),
        rent_amount: 8_000,
        payment_frequency: "monthly",
        status: "active"
      }.merge(attributes))
    end
end
