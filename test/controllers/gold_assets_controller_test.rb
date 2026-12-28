require "test_helper"

class GoldAssetsControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
    GoldPriceSnapshot.record_board!(
      {
        "24k" => { dealer_buy_price: 6000, dealer_sell_price: 6100 },
        "21k" => { dealer_buy_price: 5250, dealer_sell_price: 5350 },
        "18k" => { dealer_buy_price: 4500, dealer_sell_price: 4600 },
        "gold_pound" => { dealer_buy_price: 42000, dealer_sell_price: 42800 }
      },
      source: "iSagha"
    )
    @gold_asset = GoldAsset.create!(
      subtype: "bar",
      karat: "21k",
      weight_grams: 10,
      purchase_price_per_gram: 5000,
      purchase_date: 1.year.ago.to_date,
      auto_update: true
    )
    @account = families(:dylan_family).accounts.create!(
      name: "Family Gold",
      accountable: @gold_asset,
      balance: 52500,
      currency: "EGP",
      owner: @user
    )
  end

  test "shows new form" do
    Family.any_instance.stubs(:get_link_token).returns("test-link-token")

    get new_gold_asset_path
    assert_response :success
  end

  test "shows edit form" do
    get edit_gold_asset_path(@account)
    assert_response :success
  end

  test "creates a gold account in EGP with computed resale value" do
    assert_difference -> { Account.count } => 1, -> { GoldAsset.count } => 1 do
      post gold_assets_path, params: {
        account: {
          name: "Wedding gold",
          currency: "USD",
          accountable_type: "GoldAsset",
          opening_balance_date: 2.years.ago.to_date,
          accountable_attributes: {
            subtype: "jewelry",
            karat: "21k",
            weight_grams: 20,
            purchase_price_per_gram: 4800,
            workmanship_fees: 500,
            purchase_date: 2.years.ago.to_date,
            auto_update: true
          }
        }
      }
    end

    account = Account.order(:created_at).last
    assert_equal "EGP", account.currency
    assert_equal 105000, account.balance
    assert_equal 96500, account.gold_asset.total_cost
    assert_equal 96500, account.opening_anchor_balance
    assert_redirected_to account
  end

  test "same-day purchase stores cost on the gold asset and opens at resale value" do
    post gold_assets_path, params: {
      account: {
        name: "Bought today",
        accountable_type: "GoldAsset",
        accountable_attributes: {
          subtype: "bar",
          karat: "24k",
          weight_grams: 10,
          purchase_price_per_gram: 5000,
          workmanship_fees: 0,
          purchase_date: Date.current,
          auto_update: true
        }
      }
    }

    account = Account.order(:created_at).last
    opening_entry = account.valuations.opening_anchor.includes(:entry).first.entry
    assert_equal 50000, account.gold_asset.total_cost
    assert_equal 60000, account.balance
    assert_equal 60000, account.opening_anchor_balance
    assert_equal Date.current, account.opening_anchor_date
    assert_equal "Opening resale value", opening_entry.name
  end

  test "historical purchase opens at cost and keeps the purchase price label" do
    post gold_assets_path, params: {
      account: {
        name: "Bought last year",
        accountable_type: "GoldAsset",
        accountable_attributes: {
          subtype: "bar",
          karat: "24k",
          weight_grams: 10,
          purchase_price_per_gram: 5000,
          workmanship_fees: 0,
          purchase_date: 1.year.ago.to_date,
          auto_update: true
        }
      }
    }

    created = Account.order(:created_at).last
    opening_entry = created.valuations.opening_anchor.includes(:entry).first.entry
    assert_equal 50000, created.gold_asset.total_cost
    assert_equal 50000, created.opening_anchor_balance
    assert_equal "Original purchase price", opening_entry.name
  end

  test "new gold pound form labels purchase price per coin" do
    Family.any_instance.stubs(:get_link_token).returns("test-link-token")

    get new_gold_asset_path
    assert_response :success
    assert_select "[data-gold-asset-form-coin-price-label-value=?]", "Purchase price per pound (coin) (EGP)"
  end

  test "currency stays EGP on update" do
    patch gold_asset_path(@account), params: {
      account: {
        name: @account.name,
        currency: "EUR",
        accountable_attributes: { id: @gold_asset.id, notes: "kept" }
      }
    }

    assert_equal "EGP", @account.reload.currency
  end

  test "overview shows resale, market buy, and spread labels" do
    get account_path(@account, tab: "overview")
    assert_response :success
    assert_includes response.body, "Resale price (dealer buys)"
    assert_includes response.body, "Market buy price (dealer sells)"
    assert_includes response.body, "Buy vs sell spread"
    assert_includes response.body, "Open Gold Zakat Calculator"
    assert_includes response.body, "Pure 24K equivalent"
  end

  test "new and edit forms include zakat exemption and hawl start date" do
    Family.any_instance.stubs(:get_link_token).returns("test-link-token")

    get new_gold_asset_path
    assert_response :success
    assert_includes response.body, "Exempt from Zakat"
    assert_includes response.body, "Hawl start date"

    get edit_gold_asset_path(@account)
    assert_response :success
    assert_includes response.body, "Exempt from Zakat"
    assert_includes response.body, "Hawl start date"
  end

  test "creates and updates zakat exemption and hawl start date" do
    post gold_assets_path, params: {
      account: {
        name: "Personal jewelry",
        accountable_type: "GoldAsset",
        accountable_attributes: {
          subtype: "jewelry",
          karat: "21k",
          weight_grams: 20,
          purchase_price_per_gram: 4800,
          workmanship_fees: 0,
          purchase_date: 2.years.ago.to_date,
          auto_update: true,
          zakat_exempt: true,
          hawl_start_date: Date.new(2025, 3, 1)
        }
      }
    }

    created = Account.order(:created_at).last.gold_asset
    assert created.zakat_exempt?
    assert_equal Date.new(2025, 3, 1), created.hawl_start_date

    patch gold_asset_path(@account), params: {
      account: {
        name: @account.name,
        accountable_attributes: {
          id: @gold_asset.id,
          zakat_exempt: true,
          hawl_start_date: Date.new(2025, 4, 15)
        }
      }
    }

    @gold_asset.reload
    assert @gold_asset.zakat_exempt?
    assert_equal Date.new(2025, 4, 15), @gold_asset.hawl_start_date
  end

  test "overview zakat card ignores an unshared same-family gold account" do
    member = users(:family_member)
    member_gold = GoldAsset.create!(
      subtype: "bar",
      karat: "24k",
      weight_grams: 10,
      purchase_price_per_gram: 5000,
      purchase_date: 400.days.ago.to_date
    )
    member_account = families(:dylan_family).accounts.create!(
      name: "Member gold",
      accountable: member_gold,
      balance: 60000,
      currency: "EGP",
      owner: member
    )

    sign_in member
    get account_path(member_account, tab: "overview")
    assert_response :success
    assert_includes response.body, "Combined accessible gold is below 85g Nisab"
    refute_includes response.body, "Family Gold"
  end

  test "gold accounts are included in net worth" do
    ExchangeRate.create!(from_currency: "EGP", to_currency: "USD", rate: 0.02, date: Date.current)
    balance_sheet = @user.family.balance_sheet(user: @user)
    gold_group = balance_sheet.assets.account_groups.find { |group| group.key == "gold_asset" }

    assert gold_group
    assert_includes gold_group.accounts.map(&:id), @account.id
    assert_operator balance_sheet.net_worth, :>, 0
  end
end
