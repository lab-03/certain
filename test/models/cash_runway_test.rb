require "test_helper"

class CashRunwayTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @user = users(:family_admin)
    @family = families(:dylan_family)
    RecurringTransaction.where(family: @family).update_all(status: "paused")
    @setting = CashRunwaySetting.for(@family)
    @as_of = Date.current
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

  test "forecast never creates ledger transactions" do
    assert_no_difference [ "Entry.count", "Transaction.count" ] do
      CashRunway.new(user: @user, setting: @setting, as_of: @as_of).months
    end
  end
end
