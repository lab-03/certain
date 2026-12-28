require "test_helper"

class GoldPriceSnapshotTest < ActiveSupport::TestCase
  def valid_quotes
    {
      "24k" => { dealer_buy_price: 6342.75, dealer_sell_price: 6400 },
      "21k" => { dealer_buy_price: 5550, dealer_sell_price: 5600 },
      "18k" => { dealer_buy_price: 4757.25, dealer_sell_price: 4800 },
      "gold_pound" => { dealer_buy_price: 44400, dealer_sell_price: 44800 }
    }
  end

  test "records a complete board from one source" do
    snapshots = GoldPriceSnapshot.record_board!(valid_quotes, source: "iSagha")

    assert_equal 4, snapshots.size
    assert_equal %w[24k 21k 18k gold_pound].sort, snapshots.map(&:karat).sort
    assert_equal [ "iSagha" ], snapshots.map(&:source).uniq
    assert_equal 1, snapshots.map(&:fetched_at).uniq.size
  end

  test "rejects a board missing a karat" do
    quotes = valid_quotes.except("18k")

    assert_raises(ArgumentError) { GoldPriceSnapshot.record_board!(quotes, source: "iSagha") }
    assert_equal 0, GoldPriceSnapshot.count
  end

  test "rejects zero prices" do
    quotes = valid_quotes
    quotes["24k"][:dealer_buy_price] = 0

    assert_raises(ArgumentError) { GoldPriceSnapshot.validate_board!(quotes) }
  end

  test "rejects a buy price above the sell price" do
    quotes = valid_quotes
    quotes["21k"][:dealer_buy_price] = 5700
    quotes["21k"][:dealer_sell_price] = 5600

    assert_raises(ArgumentError) { GoldPriceSnapshot.validate_board!(quotes) }
  end

  test "rejects inverted karat prices" do
    quotes = valid_quotes
    quotes["18k"][:dealer_buy_price] = 6000

    assert_raises(ArgumentError) { GoldPriceSnapshot.validate_board!(quotes) }
  end

  test "rejects a gold pound price far from 8 times 21k" do
    quotes = valid_quotes
    quotes["gold_pound"][:dealer_buy_price] = 1000
    quotes["gold_pound"][:dealer_sell_price] = 1100

    assert_raises(ArgumentError) { GoldPriceSnapshot.validate_board!(quotes) }
  end

  test "marks snapshots older than 12 hours as stale" do
    GoldPriceSnapshot.record_board!(valid_quotes, source: "iSagha", fetched_at: 13.hours.ago)

    assert GoldPriceSnapshot.stale?
  end

  test "does not insert duplicate snapshots when the latest board is unchanged" do
    first_fetch = 2.hours.ago
    GoldPriceSnapshot.record_board!(valid_quotes, source: "iSagha", fetched_at: first_fetch)

    assert_no_difference "GoldPriceSnapshot.count" do
      GoldPriceSnapshot.record_board!(valid_quotes, source: "iSagha", fetched_at: Time.current)
    end

    assert_equal 4, GoldPriceSnapshot.count
    assert GoldPriceSnapshot.latest_for("21k").fetched_at > first_fetch
    assert_equal 1, GoldPriceSnapshot.trend_for("21k").size
  end

  test "inserts a new board when prices change" do
    GoldPriceSnapshot.record_board!(valid_quotes, source: "iSagha")
    changed = valid_quotes.deep_dup
    changed["21k"][:dealer_buy_price] = 5560
    changed["21k"][:dealer_sell_price] = 5610

    assert_difference "GoldPriceSnapshot.count", 4 do
      GoldPriceSnapshot.record_board!(changed, source: "iSagha")
    end
  end
end
