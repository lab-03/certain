require "test_helper"

class CashRaiseCalculatorTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @family = families(:dylan_family)
    @as_of = Date.current
    ExchangeRate.find_or_create_by!(from_currency: "EGP", to_currency: "USD", date: @as_of) { |rate| rate.rate = 0.02 }
    GoldPriceSnapshot.record_board!(
      {
        "24k" => { dealer_buy_price: 6000, dealer_sell_price: 6100 },
        "21k" => { dealer_buy_price: 5250, dealer_sell_price: 5350 },
        "18k" => { dealer_buy_price: 4500, dealer_sell_price: 4600 },
        "gold_pound" => { dealer_buy_price: 42000, dealer_sell_price: 42800 }
      },
      source: "Test"
    )
  end

  test "ranks household cash ahead of a fund with a spread" do
    calculator = CashRaiseCalculator.new(user: @user, amount: "1000", needed_by: (@as_of + 10).iso8601, as_of: @as_of)
    cash = calculator.ranked_sources.find { |source| source.account == accounts(:depository) }
    fund = calculator.ranked_sources.find { |source| source.account == accounts(:investment) }

    assert cash.covers
    assert_equal BigDecimal("0"), cash.cost
    assert_operator fund.cost, :>, cash.cost
  end

  test "uses gold dealer buy value without subtracting making charges again" do
    gold = create_gold_account!(workmanship_fees: 500)
    calculator = CashRaiseCalculator.new(user: @user, amount: "100", needed_by: (@as_of + 10).iso8601, as_of: @as_of)
    source = calculator.sources.find { |row| row.account == gold }

    expected = convert_gold(gold.accountable.resale_value)
    assert_equal expected, source.gross
    refute_equal convert_gold(gold.accountable.resale_value - 500), source.gross
  end

  test "suggests a cheapest combination and a shortfall" do
    accounts(:depository).update!(balance: 100)
    accounts(:connected).update!(balance: 100)
    accounts(:investment).update!(balance: 100)
    accounts(:crypto).update!(balance: 100)

    calculator = CashRaiseCalculator.new(user: @user, amount: "100000", needed_by: (@as_of + 10).iso8601, as_of: @as_of)

    assert calculator.combination.any?
    assert_operator calculator.shortfall, :>, 0
    assert_equal calculator.combination_net + calculator.shortfall, calculator.needed_amount
  end

  test "lists a source as too late when settlement misses the date" do
    calculator = CashRaiseCalculator.new(user: @user, amount: "100", needed_by: @as_of.iso8601, as_of: @as_of)
    calculator.save_sources!(
      [ { account_id: accounts(:investment).id, spread_percent: "0.5", fixed_fee: "0", settlement_days: "5", excluded: "0" } ],
      accessible_account_ids: @user.finance_accounts.pluck(:id)
    )

    late = CashRaiseCalculator.new(user: @user, amount: "100", needed_by: @as_of.iso8601, as_of: @as_of)
    assert_includes late.too_late_sources.map { |source| source.account.id }, accounts(:investment).id
    refute_includes late.ranked_sources.map { |source| source.account.id }, accounts(:investment).id
  end

  test "leaves out a missing exchange rate instead of guessing" do
    euro = @family.accounts.create!(
      name: "Euro cash",
      accountable: Depository.create!,
      balance: 400,
      currency: "EUR",
      owner: @user
    )

    calculator = CashRaiseCalculator.new(user: @user, amount: "100", needed_by: @as_of.iso8601, as_of: @as_of)
    source = calculator.sources.find { |row| row.account == euro }

    assert_equal :missing_rate, source.unavailable_reason
    assert_includes calculator.missing_rate_currencies, "EUR"
  end

  test "leaves out gold when no dealer buy price is available" do
    GoldPriceSnapshot.delete_all
    gold = create_gold_account!
    gold.accountable.update!(auto_update: true, manual_buy_price: nil)

    calculator = CashRaiseCalculator.new(user: @user, amount: "100", needed_by: @as_of.iso8601, as_of: @as_of)
    source = calculator.sources.find { |row| row.account == gold }

    assert_equal :missing_gold_price, source.unavailable_reason
    assert_includes calculator.missing_gold_prices, gold.name
  end

  test "does not include inaccessible accounts" do
    private_account = @family.accounts.create!(
      name: "Private cash",
      accountable: Depository.create!,
      balance: 9999,
      currency: "USD",
      owner: @user
    )

    member = CashRaiseCalculator.new(user: users(:family_member), amount: "100", needed_by: @as_of.iso8601, as_of: @as_of)
    refute_includes member.sources.map { |source| source.account.id }, private_account.id
  end

  test "marks a zero or negative balance as unavailable" do
    accounts(:depository).update!(balance: 0)
    zero = CashRaiseCalculator.new(user: @user, amount: "100", needed_by: (@as_of + 10).iso8601, as_of: @as_of)
    source = zero.sources.find { |row| row.account == accounts(:depository) }

    assert_equal :no_balance, source.unavailable_reason
    refute_includes zero.ranked_sources.map { |row| row.account.id }, accounts(:depository).id

    accounts(:depository).update!(balance: -10)
    negative = CashRaiseCalculator.new(user: @user, amount: "100", needed_by: (@as_of + 10).iso8601, as_of: @as_of)
    assert_equal :no_balance, negative.sources.find { |row| row.account == accounts(:depository) }.unavailable_reason
  end

  test "marks a source unavailable when fees consume its whole value" do
    accounts(:investment).update!(balance: 8)
    CashRaiseSource.create!(
      family: @family,
      account: accounts(:investment),
      spread_percent: 0,
      fixed_fee: 8,
      settlement_days: 0
    )

    calculator = CashRaiseCalculator.new(user: @user, amount: "100", needed_by: (@as_of + 10).iso8601, as_of: @as_of)
    source = calculator.sources.find { |row| row.account == accounts(:investment) }

    assert_equal :fees_exceed_value, source.unavailable_reason
    refute_includes calculator.ranked_sources.map { |row| row.account.id }, accounts(:investment).id
  end

  test "rejects a non-numeric amount" do
    calculator = CashRaiseCalculator.new(user: @user, amount: "abc", needed_by: @as_of.iso8601, as_of: @as_of)

    assert_nil calculator.needed_amount
    assert_equal :not_a_number, calculator.amount_error
  end

  private
    def create_gold_account!(workmanship_fees: 0)
      gold_asset = GoldAsset.create!(
        subtype: "bar",
        karat: "24k",
        weight_grams: 10,
        purchase_price_per_gram: 5000,
        workmanship_fees: workmanship_fees,
        purchase_date: @as_of
      )
      @family.accounts.create!(
        name: "Household gold",
        accountable: gold_asset,
        balance: gold_asset.resale_value || 1,
        currency: "EGP",
        owner: @user
      )
    end

    def convert_gold(amount)
      Planning::Money.convert(amount, "EGP", @family.currency, date: @as_of, missing: Set.new)
    end
end
