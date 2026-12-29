require "test_helper"

class CashRunwayTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @user = users(:family_admin)
    @family = families(:dylan_family)
    RecurringTransaction.where(family: @family).update_all(status: "paused")
    @setting = CashRunwaySetting.for(@family)
    travel_to Date.current.beginning_of_month
    @as_of = Date.current
  end

  teardown do
    travel_back
  end

  test "starting cash sums accessible depository balances" do
    runway = CashRunway.new(user: @user, setting: @setting, as_of: @as_of)

    expected = runway.cash_accounts.sum { |account| account.balance.to_d }
    assert_equal expected, runway.starting_cash
    assert_equal BigDecimal("10000"), runway.starting_cash
    assert runway.cash_accounts.all? { |account| account.accountable_type == "Depository" }
  end

  test "history median ignores transfers and excluded property categories" do
    rent = @family.categories.create!(name: "Rent income", color: "#6172F3", lucide_icon: "home")
    3.times do |index|
      month = (@as_of.beginning_of_month - (index + 1).months) + 4.days
      create_transaction(account: accounts(:depository), amount: -2000, date: month, name: "Salary", category: categories(:income))
      create_transaction(account: accounts(:depository), amount: 400, date: month, name: "Groceries", category: categories(:food_and_drink))
      create_transaction(account: accounts(:depository), amount: -800, date: month, name: "Tenant rent", category: rent)
      create_transaction(account: accounts(:depository), amount: 150, date: month, name: "Move to savings", kind: "funds_movement")
    end

    runway = CashRunway.new(user: @user, setting: @setting, as_of: @as_of)
    assert_equal BigDecimal("2800"), runway.historical_income
    assert_equal BigDecimal("400"), runway.historical_spending

    @setting.excluded_category_ids = [ rent.id ]
    excluded = CashRunway.new(user: @user, setting: @setting, as_of: @as_of)
    assert_equal BigDecimal("2000"), excluded.historical_income
    assert_equal BigDecimal("400"), excluded.historical_spending
  end

  test "combines recurring amounts with history without double counting" do
    2.times do |index|
      month = (@as_of.beginning_of_month - (index + 1).months) + 4.days
      create_transaction(account: accounts(:depository), amount: -3000, date: month, name: "Salary")
      create_transaction(account: accounts(:depository), amount: 500, date: month, name: "Food")
    end

    RecurringTransaction.create!(
      family: @family,
      account: accounts(:depository),
      name: "Salary",
      amount: -3000,
      currency: "USD",
      expected_day_of_month: 1,
      last_occurrence_date: 1.month.ago.to_date,
      next_expected_date: 1.month.from_now.to_date,
      status: "active",
      bill_type: "income",
      manual: true
    )
    RecurringTransaction.create!(
      family: @family,
      account: accounts(:depository),
      name: "Internet",
      amount: 80,
      currency: "USD",
      expected_day_of_month: 8,
      last_occurrence_date: 1.month.ago.to_date,
      next_expected_date: 1.month.from_now.to_date,
      status: "active",
      bill_type: "bill",
      manual: true
    )

    runway = CashRunway.new(user: @user, setting: @setting, as_of: @as_of)
    assert_equal BigDecimal("3000"), runway.derived_income
    assert_equal BigDecimal("500"), runway.derived_spending
  end

  test "user overrides replace derived income and spending" do
    @setting.monthly_income_override = 1111
    @setting.monthly_spending_override = 222
    runway = CashRunway.new(user: @user, setting: @setting, as_of: @as_of)

    assert_equal BigDecimal("1111"), runway.expected_income
    assert_equal BigDecimal("222"), runway.expected_spending
  end

  test "includes scheduled property rent and installments" do
    property = properties(:one)
    contract = property.rent_contracts.create!(
      tenant_name: "Nour Ali",
      start_date: @as_of.beginning_of_month,
      end_date: 1.year.from_now.to_date,
      rent_amount: 8000,
      payment_frequency: "monthly",
      status: "active"
    )
    contract.generate_schedule!
    property.installments.create!(kind: "one_off", due_date: @as_of.next_month.beginning_of_month + 3.days, amount: 1500, label: "Installment")

    runway = CashRunway.new(user: @user, setting: @setting, as_of: @as_of)
    current = runway.months.first
    nxt = runway.months.second

    assert current.property_rent >= 8000
    assert_equal BigDecimal("1500"), nxt.property_installments
  end

  test "includes developer charge installments in property payments" do
    property = properties(:one)
    charge = property.developer_charges.create!(
      kind: "club_membership",
      amount: 2400,
      due_date: @as_of.next_month.beginning_of_month + 5.days
    )
    charge.adopt_existing_or_generate!

    runway = CashRunway.new(user: @user, setting: @setting, as_of: @as_of)
    assert_equal BigDecimal("2400"), runway.months.second.property_installments
  end

  test "runway if income stopped uses cash and spending" do
    accounts(:depository).update!(balance: 1000)
    accounts(:connected).update!(balance: 0)
    @setting.monthly_income_override = 0
    @setting.monthly_spending_override = 400
    runway = CashRunway.new(user: @user, setting: @setting, as_of: @as_of)

    assert_equal 2, runway.runway_if_income_stopped
    assert runway.months_if_income_stopped.third.below_zero
  end

  test "flags months below the safety buffer" do
    accounts(:depository).update!(balance: 500)
    accounts(:connected).update!(balance: 0)
    @setting.monthly_income_override = 0
    @setting.monthly_spending_override = 100
    @setting.safety_buffer = 450
    runway = CashRunway.new(user: @user, setting: @setting, as_of: @as_of)

    assert runway.months.first.below_buffer
    assert runway.shortfall_months.any?
  end

  test "leaves out amounts when an exchange rate is missing" do
    euro = Depository.create!
    @family.accounts.create!(
      name: "Euro cash",
      accountable: euro,
      balance: 200,
      currency: "EUR",
      owner: @user
    )

    ExchangeRate.stubs(:find_or_fetch_rate).returns(nil)
    runway = CashRunway.new(user: @user, setting: @setting, as_of: @as_of)

    assert_includes runway.missing_rate_currencies, "EUR"
    refute_includes runway.cash_accounts.map(&:name), nil
    usd_cash = runway.cash_accounts.select { |account| account.currency == "USD" }.sum { |account| account.balance.to_d }
    assert_equal usd_cash, runway.starting_cash
    assert_equal BigDecimal("10000"), runway.starting_cash
  end

  test "does not include inaccessible cash accounts" do
    private_account = @family.accounts.create!(
      name: "Private cash",
      accountable: Depository.create!,
      balance: 9999,
      currency: "USD",
      owner: @user
    )

    member_runway = CashRunway.new(user: users(:family_member), setting: @setting, as_of: @as_of)
    refute_includes member_runway.cash_accounts.map(&:id), private_account.id
  end

  test "excludes property cost-tag transactions from the baseline by default" do
    tag = tags(:one)
    properties(:one).update!(cost_tag: tag)
    3.times do |index|
      month = (@as_of.beginning_of_month - (index + 1).months) + 4.days
      create_transaction(account: accounts(:depository), amount: -2000, date: month, name: "Salary")
      tagged = create_transaction(account: accounts(:depository), amount: -800, date: month, name: "Tagged rent")
      tagged.entryable.tags << tag
    end

    runway = CashRunway.new(user: @user, setting: @setting, as_of: @as_of)
    assert_equal BigDecimal("2000"), runway.historical_income
    assert runway.removals.any? { |removal| removal.kind == :cost_tag }
  end

  test "does not subtract a recorded receipt twice when the bank row is cost-tagged" do
    tag = tags(:one)
    properties(:one).update!(cost_tag: tag)
    property = properties(:one)
    contract = property.rent_contracts.create!(
      tenant_name: "Nour Ali",
      start_date: @as_of.beginning_of_month - 3.months,
      end_date: 1.year.from_now.to_date,
      rent_amount: 800,
      payment_frequency: "monthly",
      status: "active"
    )
    contract.generate_schedule!

    3.times do |index|
      month = (@as_of.beginning_of_month - (index + 1).months) + 4.days
      create_transaction(account: accounts(:depository), amount: -2000, date: month, name: "Salary")
      tagged = create_transaction(account: accounts(:depository), amount: -800, date: month, name: "Tagged rent")
      tagged.entryable.tags << tag
      due = contract.dues.find { |row| row.due_date.beginning_of_month == month.beginning_of_month }
      due.record_receipt!(amount: 800, received_on: month) if due
    end

    runway = CashRunway.new(user: @user, setting: @setting, as_of: @as_of)
    assert_equal BigDecimal("2000"), runway.historical_income
  end

  test "a recorded receipt with no bank row does not reduce other income" do
    property = properties(:one)
    contract = property.rent_contracts.create!(
      tenant_name: "Nour Ali",
      start_date: @as_of.beginning_of_month - 3.months,
      end_date: 1.year.from_now.to_date,
      rent_amount: 800,
      payment_frequency: "monthly",
      status: "active"
    )
    contract.generate_schedule!

    3.times do |index|
      month = (@as_of.beginning_of_month - (index + 1).months) + 4.days
      create_transaction(account: accounts(:depository), amount: -2000, date: month, name: "Salary")
      due = contract.dues.find { |row| row.due_date.beginning_of_month == month.beginning_of_month }
      due.record_receipt!(amount: 800, received_on: month) if due
    end

    runway = CashRunway.new(user: @user, setting: @setting, as_of: @as_of)
    assert_equal BigDecimal("2000"), runway.historical_income
  end

  test "a recorded installment with no bank row does not reduce other spending" do
    property = properties(:one)
    3.times do |index|
      month = (@as_of.beginning_of_month - (index + 1).months) + 4.days
      create_transaction(account: accounts(:depository), amount: 400, date: month, name: "Groceries")
      installment = property.installments.create!(kind: "one_off", due_date: month, amount: 500, label: "Charge")
      installment.record_payment!(amount: 500, paid_on: month)
    end

    runway = CashRunway.new(user: @user, setting: @setting, as_of: @as_of)
    assert_equal BigDecimal("400"), runway.historical_spending
  end

  test "prefers a cost-tagged bank row when a recorded receipt matches more than one row" do
    tag = tags(:one)
    properties(:one).update!(cost_tag: tag)
    property = properties(:one)
    contract = property.rent_contracts.create!(
      tenant_name: "Nour Ali",
      start_date: @as_of.beginning_of_month - 3.months,
      end_date: 1.year.from_now.to_date,
      rent_amount: 800,
      payment_frequency: "monthly",
      status: "active"
    )
    contract.generate_schedule!

    3.times do |index|
      month = (@as_of.beginning_of_month - (index + 1).months) + 4.days
      create_transaction(account: accounts(:depository), amount: -2000, date: month, name: "Salary")
      create_transaction(account: accounts(:depository), amount: -800, date: month, name: "Untagged rent")
      tagged = create_transaction(account: accounts(:depository), amount: -800, date: month + 1.day, name: "Tagged rent")
      tagged.entryable.tags << tag
      due = contract.dues.find { |row| row.due_date.beginning_of_month == month.beginning_of_month }
      due.record_receipt!(amount: 800, received_on: month) if due
    end

    runway = CashRunway.new(user: @user, setting: @setting, as_of: @as_of)
    assert_equal BigDecimal("2800"), runway.historical_income
    assert_equal 3, runway.removals.count { |removal| removal.kind == :cost_tag }
    refute runway.removals.any? { |removal| removal.label == "Untagged rent" }
  end

  test "matches recorded property receipts to bank rows within a few days" do
    property = properties(:one)
    contract = property.rent_contracts.create!(
      tenant_name: "Nour Ali",
      start_date: @as_of.beginning_of_month - 3.months,
      end_date: 1.year.from_now.to_date,
      rent_amount: 800,
      payment_frequency: "monthly",
      status: "active"
    )
    contract.generate_schedule!

    3.times do |index|
      month = (@as_of.beginning_of_month - (index + 1).months) + 4.days
      create_transaction(account: accounts(:depository), amount: -2000, date: month, name: "Salary")
      create_transaction(account: accounts(:depository), amount: -800, date: month + 1.day, name: "Uncategorized rent")
      due = contract.dues.find { |row| row.due_date.beginning_of_month == month.beginning_of_month }
      due.record_receipt!(amount: 800, received_on: month + 3.days) if due
    end

    runway = CashRunway.new(user: @user, setting: @setting, as_of: @as_of)
    assert_equal BigDecimal("2000"), runway.historical_income
    assert runway.removals.any? { |removal| removal.kind == :recorded_property }
  end

  test "current month only projects remaining expected income and spending" do
    travel_to Date.current.end_of_month
    @as_of = Date.current
    monthly = @as_of.end_of_month.day * 100
    @setting.monthly_income_override = monthly
    @setting.monthly_spending_override = monthly
    runway = CashRunway.new(user: @user, setting: @setting, as_of: @as_of)

    current = runway.months.first
    assert_equal BigDecimal("100"), current.income
    assert_equal BigDecimal("100"), current.spending
    assert_equal monthly, runway.months.second.income
  end

  test "does not include a shared cash account left out of finances" do
    member = users(:family_member)
    account_shares(:depository_shared_with_member).update!(include_in_finances: false)

    member_runway = CashRunway.new(user: member, setting: @setting, as_of: @as_of)
    refute_includes member_runway.cash_accounts.map(&:id), accounts(:depository).id
  end

  test "forecast never creates ledger transactions" do
    assert_no_difference [ "Entry.count", "Transaction.count" ] do
      CashRunway.new(user: @user, setting: @setting, as_of: @as_of).months
    end
  end
end
