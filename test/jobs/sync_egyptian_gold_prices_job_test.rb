require "test_helper"

class SyncEgyptianGoldPricesJobTest < ActiveJob::TestCase
  setup do
    @family = families(:dylan_family)
    @gold_asset = GoldAsset.create!(
      subtype: "bar",
      karat: "21k",
      weight_grams: 10,
      purchase_price_per_gram: 5000,
      workmanship_fees: 0,
      purchase_date: 1.year.ago.to_date,
      auto_update: true
    )
    @account = @family.accounts.create!(
      name: "Gold Bar",
      accountable: @gold_asset,
      balance: 50000,
      currency: "EGP",
      owner: users(:family_admin)
    )
    @html = file_fixture("gold/isagha.html").read
  end

  test "fetches prices once, stores snapshots, and updates auto-updating gold accounts" do
    stub_request(:get, "https://market.isagha.com/").to_return(status: 200, body: @html)

    assert_difference "GoldPriceSnapshot.count", 4 do
      SyncEgyptianGoldPricesJob.perform_now
    end

    assert_equal 55500, @account.reload.balance
    assert_equal 50000, @gold_asset.reload.total_cost
  end

  test "does not overwrite balances when every source fails" do
    GoldPriceSnapshot.record_board!(
      {
        "24k" => { dealer_buy_price: 6000, dealer_sell_price: 6100 },
        "21k" => { dealer_buy_price: 5250, dealer_sell_price: 5350 },
        "18k" => { dealer_buy_price: 4500, dealer_sell_price: 4600 },
        "gold_pound" => { dealer_buy_price: 42000, dealer_sell_price: 42800 }
      },
      source: "iSagha"
    )
    stub_request(:get, "https://market.isagha.com/").to_return(status: 500, body: "down")
    stub_request(:get, "https://www.gold-price-today.com/egypt/").to_return(status: 500, body: "down")

    assert_no_difference "GoldPriceSnapshot.count" do
      assert_raises(Gold::PriceFetcher::FetchError) { SyncEgyptianGoldPricesJob.perform_now }
    end

    assert_equal 50000, @account.reload.balance
  end

  test "falls back to Gold Price Today when iSagha fails" do
    fallback_html = file_fixture("gold/gold_price_today.html").read
    stub_request(:get, "https://market.isagha.com/").to_return(status: 500, body: "down")
    stub_request(:get, "https://www.gold-price-today.com/egypt/").to_return(status: 200, body: fallback_html)

    assert_difference "GoldPriceSnapshot.count", 4 do
      SyncEgyptianGoldPricesJob.perform_now
    end

    assert_equal "Gold Price Today", GoldPriceSnapshot.latest_for("21k").source
  end

  test "does not add duplicate snapshots when a refresh returns the same prices" do
    stub_request(:get, "https://market.isagha.com/").to_return(status: 200, body: @html)

    SyncEgyptianGoldPricesJob.perform_now

    assert_no_difference "GoldPriceSnapshot.count" do
      SyncEgyptianGoldPricesJob.perform_now
    end
  end

  test "same-day purchase keeps cost basis on the gold asset after a price refresh" do
    @gold_asset.update!(purchase_date: Date.current)
    @account.set_opening_anchor_balance(balance: @gold_asset.total_cost, date: Date.current) if @account.respond_to?(:set_opening_anchor_balance)
    stub_request(:get, "https://market.isagha.com/").to_return(status: 200, body: @html)

    SyncEgyptianGoldPricesJob.perform_now

    assert_equal 50000, @gold_asset.reload.total_cost
    assert_equal 55500, @account.reload.balance
  end
end
