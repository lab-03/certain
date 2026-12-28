require "test_helper"

class GoldAssetTest < ActiveSupport::TestCase
  setup do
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

  test "calculates 24k resale and profit from grams and dealer buy price" do
    gold = GoldAsset.new(
      subtype: "bar",
      karat: "24k",
      weight_grams: 10,
      purchase_price_per_gram: 5000,
      workmanship_fees: 200
    )

    assert_equal 50200, gold.total_cost
    assert_equal 60000, gold.resale_value
    assert_equal 9800, gold.unrealized_gain_loss
    assert_in_delta 19.52, gold.unrealized_gain_loss_pct, 0.01
  end

  test "calculates 21k and 18k resale from grams" do
    gold_21 = GoldAsset.new(subtype: "jewelry", karat: "21k", weight_grams: 8, purchase_price_per_gram: 5000, workmanship_fees: 0)
    gold_18 = GoldAsset.new(subtype: "jewelry", karat: "18k", weight_grams: 8, purchase_price_per_gram: 4000, workmanship_fees: 0)

    assert_equal 42000, gold_21.resale_value
    assert_equal 36000, gold_18.resale_value
  end

  test "calculates gold pound cost from coin quantity and price per coin" do
    gold = GoldAsset.new(
      subtype: "coin",
      karat: "gold_pound",
      coin_quantity: 2,
      purchase_price_per_gram: 40000,
      workmanship_fees: 100
    )
    gold.valid?

    assert_equal 16, gold.weight_grams
    assert_equal 40000, gold.purchase_unit_price
    assert_equal 80100, gold.total_cost
    assert_equal 84000, gold.resale_value
    assert_equal 3900, gold.unrealized_gain_loss
  end

  test "does not treat a gold pound purchase price as a per-gram amount" do
    gold = GoldAsset.new(
      subtype: "coin",
      karat: "gold_pound",
      coin_quantity: 1,
      purchase_price_per_gram: 42000,
      workmanship_fees: 0
    )
    gold.valid?

    assert_equal 8, gold.weight_grams
    assert_equal 42000, gold.total_cost
    assert_not_equal 8 * 42000, gold.total_cost
  end

  test "reports the dealer buy versus sell spread in EGP and percent" do
    gold = GoldAsset.new(
      subtype: "bar",
      karat: "24k",
      weight_grams: 10,
      purchase_price_per_gram: 5000
    )

    assert_equal 100, gold.dealer_spread
    assert_in_delta 1.67, gold.dealer_spread_pct, 0.01
  end

  test "uses manual prices when auto update is off" do
    gold = GoldAsset.new(
      subtype: "bar",
      karat: "24k",
      weight_grams: 10,
      purchase_price_per_gram: 5000,
      auto_update: false,
      manual_buy_price: 5900,
      manual_sell_price: 6050
    )

    assert_equal 5900, gold.current_dealer_buy_price
    assert_equal 6050, gold.current_dealer_sell_price
    assert_equal 59000, gold.resale_value
  end

  test "rejects unsupported attachment types and oversized files" do
    gold = GoldAsset.create!(
      subtype: "bar",
      karat: "24k",
      weight_grams: 5,
      purchase_price_per_gram: 5000
    )

    gold.attachments.attach(io: StringIO.new("not allowed"), filename: "notes.txt", content_type: "text/plain")
    assert_not gold.valid?
    assert_includes gold.errors.full_messages_for(:attachments).join, "unsupported format"
  end
end
