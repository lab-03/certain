require "test_helper"

class ReturnsAfterInflationTest < ActiveSupport::TestCase
  include BalanceTestHelper

  setup do
    @user = users(:family_admin)
    @family = families(:dylan_family)
    @account = accounts(:depository)
    @start_on = Date.new(2025, 1, 1)
    @end_on = Date.new(2026, 1, 1)
    @family.accounts.where.not(id: @account.id).update_all(exclude_from_reports: true)
    @account.balances.delete_all
    create_balance(account: @account, date: @start_on, balance: 1000)
    create_balance(account: @account, date: @end_on, balance: 1300)
    @account.entries.create!(
      entryable: Transaction.create!,
      name: "Deposit",
      date: Date.new(2025, 6, 1),
      amount: -200,
      currency: "USD"
    )
    InflationObservation.create!(family: @family, currency: "USD", observed_on: @start_on, index_value: 100, source_note: "Household index")
    InflationObservation.create!(family: @family, currency: "USD", observed_on: @end_on, index_value: 110, source_note: "Household index")
    ExchangeRate.find_or_create_by!(from_currency: "USD", to_currency: "EGP", date: @start_on) { |rate| rate.rate = 50 }
    ExchangeRate.find_or_create_by!(from_currency: "USD", to_currency: "EGP", date: Date.new(2025, 6, 1)) { |rate| rate.rate = 50 }
    ExchangeRate.find_or_create_by!(from_currency: "USD", to_currency: "EGP", date: @end_on) { |rate| rate.rate = 50 }
    GoldPriceSnapshot.record_board!(
      {
        "24k" => { dealer_buy_price: 5000, dealer_sell_price: 5100 },
        "21k" => { dealer_buy_price: 4375, dealer_sell_price: 4475 },
        "18k" => { dealer_buy_price: 3750, dealer_sell_price: 3850 },
        "gold_pound" => { dealer_buy_price: 35000, dealer_sell_price: 35800 }
      },
      source: "Test",
      fetched_at: @start_on.noon
    )
    GoldPriceSnapshot.record_board!(
      {
        "24k" => { dealer_buy_price: 6250, dealer_sell_price: 6350 },
        "21k" => { dealer_buy_price: 5468.75, dealer_sell_price: 5568.75 },
        "18k" => { dealer_buy_price: 4687.5, dealer_sell_price: 4787.5 },
        "gold_pound" => { dealer_buy_price: 43750, dealer_sell_price: 44750 }
      },
      source: "Test",
      fetched_at: @end_on.noon
    )
  end

  test "separates deposits from investment return in household currency" do
    report = build_report
    view = report.household_views[:household]
    row = report.rows.find { |item| item.account == @account }

    assert view.available
    assert_equal BigDecimal("1000"), view.start_value
    assert_equal BigDecimal("1300"), view.end_value
    assert_equal BigDecimal("300"), view.change
    assert_equal BigDecimal("200"), view.flows
    assert_equal BigDecimal("100"), view.investment_return
    assert_equal BigDecimal("100"), row.views[:household].investment_return
  end

  test "deflates the ending value with dated index points" do
    view = build_report.household_views[:real]

    assert view.available
    assert_equal BigDecimal("1000"), view.start_value
    assert_in_delta 1300 * 100 / 110.0, view.end_value, 0.0001
    assert_operator view.change, :<, BigDecimal("300")
  end

  test "measures start and end in grams of gold at each date's price" do
    view = build_report.household_views[:gold]

    assert view.available
    assert_equal BigDecimal("10"), view.start_value
    assert_equal BigDecimal("10.4"), view.end_value
  end

  test "uses an annual rate only when dated figures do not cover the period" do
    @family.inflation_observations.delete_all
    InflationSetting.for(@family).update!(annual_rate: 10)

    report = build_report
    view = report.household_views[:real]

    assert_equal :annual_rate, report.inflation_source
    assert view.available
    assert_operator view.end_value, :<, BigDecimal("1300")
  end

  test "leaves the inflation view unavailable when figures are missing" do
    @family.inflation_observations.delete_all

    view = build_report.household_views[:real]

    refute view.available
    assert_equal :missing_inflation, view.reason
  end

  test "does not use a gold price from after the valuation date" do
    GoldPriceSnapshot.delete_all
    GoldPriceSnapshot.record_board!(
      {
        "24k" => { dealer_buy_price: 5000, dealer_sell_price: 5100 },
        "21k" => { dealer_buy_price: 4375, dealer_sell_price: 4475 },
        "18k" => { dealer_buy_price: 3750, dealer_sell_price: 3850 },
        "gold_pound" => { dealer_buy_price: 35000, dealer_sell_price: 35800 }
      },
      source: "Test",
      fetched_at: (@end_on + 1).noon
    )

    view = build_report.household_views[:gold]

    refute view.available
    assert_equal :missing_gold, view.reason
  end

  test "bases an installment property return on payments and rent" do
    property_account = create_property_account
    property = property_account.property
    create_balance(account: property_account, date: @start_on, balance: 1000)
    create_balance(account: property_account, date: @end_on, balance: 1200)
    installment = property.installments.create!(kind: "installment", due_date: Date.new(2025, 7, 1), amount: 400, paid_amount: 0)
    installment.payments.create!(amount: 200, paid_on: Date.new(2025, 7, 1))
    installment.update!(paid_amount: 200)
    contract = property.rent_contracts.create!(
      tenant_name: "Tenant",
      start_date: Date.new(2025, 1, 1),
      end_date: Date.new(2026, 12, 31),
      rent_amount: 50,
      payment_frequency: "monthly",
      status: "active"
    )
    due = contract.dues.create!(due_date: Date.new(2025, 8, 1), period_start: Date.new(2025, 8, 1), period_end: Date.new(2025, 8, 31), amount: 50)
    due.receipts.create!(amount: 50, received_on: Date.new(2025, 8, 2))

    row = build_report.rows.find { |item| item.account == property_account }
    view = row.views[:household]

    # Start equity 1000 - 400 unpaid = 600. End equity 1200 - 200 unpaid = 1000.
    # Capital paid 200, rent 50. Return = 1000 - 600 - 200 + 50 = 250.
    assert_equal :property_equity, row.measure
    assert_equal BigDecimal("200"), row.capital_paid
    assert_equal BigDecimal("50"), row.rent_received
    assert_equal BigDecimal("250"), view.investment_return
  end

  test "keeps an investment dividend and fee in the return" do
    brokerage = accounts(:investment)
    brokerage.update!(exclude_from_reports: false)
    brokerage.balances.delete_all
    create_balance(account: brokerage, date: @start_on, balance: 100_000)
    create_balance(account: brokerage, date: @end_on, balance: 111_500)
    brokerage.entries.create!(
      entryable: Transaction.create!(investment_activity_label: "Dividend"),
      name: "Dividend",
      date: Date.new(2025, 6, 1),
      amount: -2_000,
      currency: "USD"
    )
    brokerage.entries.create!(
      entryable: Transaction.create!(investment_activity_label: "Fee"),
      name: "Fee",
      date: Date.new(2025, 7, 1),
      amount: 500,
      currency: "USD"
    )
    brokerage.entries.create!(
      entryable: Trade.create!(security: securities(:aapl), qty: 10, price: 500, currency: "USD", investment_activity_label: "Buy"),
      name: "Buy",
      date: Date.new(2025, 8, 1),
      amount: 5_000,
      currency: "USD"
    )

    row = build_report.return_rows.find { |item| item.account == brokerage }

    # Balance rose by 11,500 after a 2,000 dividend and a 500 fee. The buy
    # stayed inside the account. None of those are external flows.
    assert_equal BigDecimal("11500"), row.views[:household].investment_return
    assert_equal BigDecimal("0"), row.views[:household].flows
  end

  test "treats cash salary and spending as flows" do
    @account.entries.create!(
      entryable: Transaction.create!,
      name: "Groceries",
      date: Date.new(2025, 7, 1),
      amount: 50,
      currency: "USD"
    )
    @account.balances.where(date: @end_on).delete_all
    create_balance(account: @account, date: @end_on, balance: 1_250)

    row = build_report.return_rows.find { |item| item.account == @account }

    # Start 1,000, deposit 200, spending 50, end 1,250. Return is 100 only
    # because the ending balance is 100 above the cash flows.
    assert_equal :cash_balance, row.measure
    assert_equal BigDecimal("150"), row.views[:household].flows
    assert_equal BigDecimal("100"), row.views[:household].investment_return
  end

  test "leaves liabilities out of the account return list" do
    loan = accounts(:loan)
    loan.update!(exclude_from_reports: false)
    loan.balances.delete_all
    create_balance(account: loan, date: @start_on, balance: 50_000)
    create_balance(account: loan, date: @end_on, balance: 40_000)

    report = build_report

    refute_includes report.return_rows.map(&:name), loan.name
    assert_includes report.rows.map(&:name), loan.name
    assert_equal BigDecimal("-49000"), report.household_views[:household].start_value
    assert_equal BigDecimal("-38700"), report.household_views[:household].end_value
  end

  test "hides accounts the user cannot access" do
    private_account = @family.accounts.create!(
      name: "Private cash",
      accountable: Depository.create!,
      balance: 9999,
      currency: "USD",
      owner: users(:family_admin)
    )
    create_balance(account: private_account, date: @start_on, balance: 9999)
    create_balance(account: private_account, date: @end_on, balance: 9999)

    names = ReturnsAfterInflation.new(user: users(:family_member), start_on: @start_on, end_on: @end_on).rows.map(&:name)

    refute_includes names, "Private cash"
  end

  private
    def build_report
      ReturnsAfterInflation.new(user: @user, start_on: @start_on, end_on: @end_on, as_of: @end_on)
    end

    def create_property_account
      @family.accounts.create!(
        name: "Installment apartment",
        accountable: Property.create!,
        balance: 1200,
        currency: "USD",
        owner: @user
      )
    end
end
