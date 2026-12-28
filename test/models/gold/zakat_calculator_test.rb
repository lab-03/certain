require "test_helper"

class Gold::ZakatCalculatorTest < ActiveSupport::TestCase
  setup do
    @family = families(:dylan_family)
    @other_family = families(:empty)
    @user = users(:family_admin)
    record_gold_board!
  end

  test "converts what-if amounts for every karat including gold pounds" do
    assert_equal BigDecimal("10"), Gold::ZakatCalculator.pure_24k_grams(karat: "24k", amount: 10)
    assert_equal BigDecimal("8.75"), Gold::ZakatCalculator.pure_24k_grams(karat: "21k", amount: 10)
    assert_equal BigDecimal("7.5"), Gold::ZakatCalculator.pure_24k_grams(karat: "18k", amount: 10)
    assert_equal BigDecimal("14.0"), Gold::ZakatCalculator.pure_24k_grams(karat: "gold_pound", amount: 2)
  end

  test "nisab is not met at 84.99g and is met at 85.00g of pure 24k" do
    create_gold_account!(family: @family, name: "Below", karat: "24k", weight_grams: BigDecimal("84.99"), purchase_date: 400.days.ago.to_date)

    calculator = Gold::ZakatCalculator.new(family: @family, user: @user)
    assert_equal BigDecimal("84.99"), calculator.total_pure_grams
    assert_not calculator.nisab_met?
    assert_equal 0, calculator.zakat_due_now
    assert_equal 0, calculator.projected_annual_zakat

    @family.accounts.where(accountable_type: "GoldAsset").destroy_all
    create_gold_account!(family: @family, name: "At nisab", karat: "24k", weight_grams: BigDecimal("85.00"), purchase_date: 400.days.ago.to_date)

    calculator = Gold::ZakatCalculator.new(family: @family, user: @user)
    assert_equal BigDecimal("85.00"), calculator.total_pure_grams
    assert calculator.nisab_met?
    assert_equal BigDecimal("510000.00"), calculator.nisab_egp_threshold
    assert_equal BigDecimal("12750.00"), calculator.zakat_due_now
  end

  test "aggregates nisab across the family and ignores exempt jewelry" do
    create_gold_account!(family: @family, name: "Bar", karat: "24k", weight_grams: 50, purchase_date: 400.days.ago.to_date)
    create_gold_account!(
      family: @family,
      name: "Jewelry",
      subtype: "jewelry",
      karat: "21k",
      weight_grams: 40,
      purchase_date: 400.days.ago.to_date,
      zakat_exempt: true
    )
    create_gold_account!(family: @family, name: "Coins", subtype: "coin", karat: "gold_pound", coin_quantity: 5, purchase_date: 400.days.ago.to_date)

    calculator = Gold::ZakatCalculator.new(family: @family, user: @user)

    # 50g 24k + 5 pounds × 7g = 85g. The 40g of 21k jewelry is exempt.
    assert_equal BigDecimal("85.0"), calculator.total_pure_grams
    assert calculator.nisab_met?
    assert_equal 3, calculator.holdings.size
    assert_equal 2, calculator.zakatable_holdings.size
    assert calculator.holdings.find { |holding| holding.name == "Jewelry" }.exempt?
  end

  test "excludes disabled gold accounts from family totals" do
    create_gold_account!(family: @family, name: "Active bar", karat: "24k", weight_grams: 40, purchase_date: 400.days.ago.to_date)
    disabled = create_gold_account!(family: @family, name: "Disabled bar", karat: "24k", weight_grams: 50, purchase_date: 400.days.ago.to_date)
    disabled.disable!

    calculator = Gold::ZakatCalculator.new(family: @family, user: @user)
    assert_equal BigDecimal("40"), calculator.total_pure_grams
    assert_equal [ "Active bar" ], calculator.holdings.map(&:name)
  end

  test "excludes draft and pending deletion gold accounts from totals" do
    create_gold_account!(family: @family, name: "Active bar", karat: "24k", weight_grams: 40, purchase_date: 400.days.ago.to_date)
    draft = create_gold_account!(family: @family, name: "Draft bar", karat: "24k", weight_grams: 50, purchase_date: 400.days.ago.to_date)
    pending = create_gold_account!(family: @family, name: "Pending bar", karat: "24k", weight_grams: 60, purchase_date: 400.days.ago.to_date)
    draft.update_column(:status, "draft")
    pending.update_column(:status, "pending_deletion")

    calculator = Gold::ZakatCalculator.new(family: @family, user: @user)
    assert_equal BigDecimal("40"), calculator.total_pure_grams
    assert_equal [ "Active bar" ], calculator.holdings.map(&:name)
  end

  test "excludes an unshared same-family gold account from the viewer totals" do
    member = users(:family_member)
    create_gold_account!(family: @family, name: "Member gold", karat: "24k", weight_grams: 10, purchase_date: 400.days.ago.to_date, owner: member)
    create_gold_account!(family: @family, name: "Admin private gold", karat: "24k", weight_grams: 80, purchase_date: 400.days.ago.to_date, owner: @user)

    calculator = Gold::ZakatCalculator.new(family: @family, user: member)
    assert_equal BigDecimal("10"), calculator.total_pure_grams
    assert_equal [ "Member gold" ], calculator.holdings.map(&:name)
    assert_not calculator.nisab_met?
  end

  test "never includes another family's gold" do
    create_gold_account!(family: @family, name: "Family bar", karat: "24k", weight_grams: 10, purchase_date: 400.days.ago.to_date)
    create_gold_account!(family: @other_family, name: "Other family bar", karat: "24k", weight_grams: 100, purchase_date: 400.days.ago.to_date, owner: users(:empty))

    calculator = Gold::ZakatCalculator.new(family: @family, user: @user)
    assert_equal BigDecimal("10"), calculator.total_pure_grams
    assert_equal [ "Family bar" ], calculator.holdings.map(&:name)
    assert_not calculator.nisab_met?
  end

  test "hawl uses 354 days and a custom start date" do
    as_of = Date.new(2026, 12, 28)
    purchase_date = as_of - 354
    account = create_gold_account!(family: @family, name: "Hawl bar", karat: "24k", weight_grams: 90, purchase_date: purchase_date)

    calculator = Gold::ZakatCalculator.new(family: @family, user: @user, as_of: as_of)
    holding = calculator.holding_for(account)
    assert holding.hawl_met
    assert_equal 0, holding.hawl_days_overdue
    assert_equal purchase_date + 354, holding.hawl_due_date

    account.gold_asset.update!(purchase_date: as_of - 353, hawl_start_date: nil)
    calculator = Gold::ZakatCalculator.new(family: @family, user: @user, as_of: as_of)
    holding = calculator.holding_for(account.reload)
    assert_not holding.hawl_met
    assert_equal 1, holding.hawl_days_remaining

    account.gold_asset.update!(hawl_start_date: as_of - 400)
    calculator = Gold::ZakatCalculator.new(family: @family, user: @user, as_of: as_of)
    holding = calculator.holding_for(account.reload)
    assert holding.hawl_met
    assert_equal 46, holding.hawl_days_overdue
  end

  test "separates zakat due now from projected annual zakat" do
    as_of = Date.new(2026, 12, 28)
    create_gold_account!(family: @family, name: "Due", karat: "24k", weight_grams: 50, purchase_date: as_of - 400)
    create_gold_account!(family: @family, name: "Waiting", karat: "24k", weight_grams: 40, purchase_date: as_of - 10)

    calculator = Gold::ZakatCalculator.new(family: @family, user: @user, as_of: as_of)
    assert calculator.nisab_met?
    # 50g × 6000 × 2.5% = 7500; both holdings × 2.5% = 13500
    assert_equal BigDecimal("7500.00"), calculator.zakat_due_now
    assert_equal BigDecimal("13500.00"), calculator.projected_annual_zakat
  end

  test "falls back when no 24k snapshot exists" do
    GoldPriceSnapshot.delete_all
    create_gold_account!(family: @family, name: "Unpriced", karat: "24k", weight_grams: 90, purchase_date: 400.days.ago.to_date)

    calculator = Gold::ZakatCalculator.new(family: @family, user: @user)
    assert_not calculator.snapshot_available?
    assert_nil calculator.nisab_egp_threshold
    assert calculator.nisab_met?
    assert_nil calculator.projected_annual_zakat
    assert_nil calculator.zakat_due_now
    assert_nil calculator.holdings.first.resale_value
  end

  private
    def record_gold_board!
      GoldPriceSnapshot.record_board!(
        {
          "24k" => { dealer_buy_price: 6000, dealer_sell_price: 6100 },
          "21k" => { dealer_buy_price: 5250, dealer_sell_price: 5350 },
          "18k" => { dealer_buy_price: 4500, dealer_sell_price: 4600 },
          "gold_pound" => { dealer_buy_price: 42000, dealer_sell_price: 42800 }
        },
        source: "iSagha"
      )
    end

    def create_gold_account!(family:, name:, karat:, purchase_date:, owner: @user, subtype: "bar", weight_grams: nil, coin_quantity: nil, zakat_exempt: false)
      gold_asset = GoldAsset.create!(
        subtype: subtype,
        karat: karat,
        weight_grams: weight_grams,
        coin_quantity: coin_quantity,
        purchase_price_per_gram: 5000,
        purchase_date: purchase_date,
        zakat_exempt: zakat_exempt
      )
      family.accounts.create!(
        name: name,
        accountable: gold_asset,
        balance: gold_asset.resale_value || gold_asset.total_cost,
        currency: "EGP",
        owner: owner
      )
    end
end
