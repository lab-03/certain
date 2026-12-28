require "test_helper"

class GoldZakatsControllerTest < ActionDispatch::IntegrationTest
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
      karat: "24k",
      weight_grams: 90,
      purchase_price_per_gram: 5000,
      purchase_date: 400.days.ago.to_date
    )
    @account = families(:dylan_family).accounts.create!(
      name: "Family Gold",
      accountable: @gold_asset,
      balance: 540000,
      currency: "EGP",
      owner: @user
    )
  end

  test "shows the family gold zakat calculator" do
    get gold_zakat_path
    assert_response :success
    assert_includes response.body, "Gold Zakat Calculator"
    assert_includes response.body, "Family Gold"
    assert_includes response.body, "What-if calculator"
    assert_includes response.body, "Nisab met"
    assert_select "[data-controller='gold-zakat-calculator']"
  end

  test "does not leak another family's gold holdings" do
    other_gold = GoldAsset.create!(
      subtype: "bar",
      karat: "24k",
      weight_grams: 200,
      purchase_price_per_gram: 5000,
      purchase_date: 400.days.ago.to_date
    )
    families(:empty).accounts.create!(
      name: "Secret Other Gold",
      accountable: other_gold,
      balance: 1_200_000,
      currency: "EGP",
      owner: users(:empty)
    )

    get gold_zakat_path
    assert_response :success
    assert_includes response.body, "Family Gold"
    refute_includes response.body, "Secret Other Gold"
  end

  test "shows a fallback when live gold prices are missing" do
    GoldPriceSnapshot.delete_all

    get gold_zakat_path
    assert_response :success
    assert_includes response.body, "Live 24K dealer prices are not available yet"
  end

  test "hides an unshared same-family gold account from another member" do
    member = users(:family_member)
    member_gold = GoldAsset.create!(
      subtype: "bar",
      karat: "24k",
      weight_grams: 10,
      purchase_price_per_gram: 5000,
      purchase_date: 400.days.ago.to_date
    )
    families(:dylan_family).accounts.create!(
      name: "Member gold",
      accountable: member_gold,
      balance: 60000,
      currency: "EGP",
      owner: member
    )

    sign_in member
    get gold_zakat_path
    assert_response :success
    assert_includes response.body, "Member gold"
    refute_includes response.body, "Family Gold"
    assert_includes response.body, "Below Nisab"
  end
end
