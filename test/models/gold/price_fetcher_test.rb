require "test_helper"

class Gold::PriceFetcherTest < ActiveSupport::TestCase
  setup do
    @fetcher = Gold::PriceFetcher.new
    @isagha_html = file_fixture("gold/isagha.html").read
    @fallback_html = file_fixture("gold/gold_price_today.html").read
  end

  test "parses iSagha gold board buy and sell prices" do
    quotes = @fetcher.parse_isagha(@isagha_html)

    assert_equal BigDecimal("6342.75"), quotes["24k"][:dealer_buy_price]
    assert_equal BigDecimal("6400"), quotes["24k"][:dealer_sell_price]
    assert_equal BigDecimal("5550"), quotes["21k"][:dealer_buy_price]
    assert_equal BigDecimal("4757.25"), quotes["18k"][:dealer_buy_price]
    assert_equal BigDecimal("44400"), quotes["gold_pound"][:dealer_buy_price]
    assert_equal BigDecimal("44800"), quotes["gold_pound"][:dealer_sell_price]
    GoldPriceSnapshot.validate_board!(quotes)
  end

  test "ignores silver rows outside the gold board" do
    quotes = @fetcher.parse_isagha(@isagha_html)

    assert_equal %w[18k 21k 24k gold_pound], quotes.keys.sort
  end

  test "parses Gold Price Today table by header text and strips thousands separators" do
    quotes = @fetcher.parse_gold_price_today(@fallback_html)

    assert_equal BigDecimal("6365"), quotes["24k"][:dealer_buy_price]
    assert_equal BigDecimal("6410"), quotes["24k"][:dealer_sell_price]
    assert_equal BigDecimal("5570"), quotes["21k"][:dealer_buy_price]
    assert_equal BigDecimal("4775"), quotes["18k"][:dealer_buy_price]
    assert_equal BigDecimal("44560"), quotes["gold_pound"][:dealer_buy_price]
    assert_equal BigDecimal("44880"), quotes["gold_pound"][:dealer_sell_price]
    GoldPriceSnapshot.validate_board!(quotes)
  end

  test "falls back to Gold Price Today when iSagha fails" do
    stub_request(:get, "https://market.isagha.com/").to_return(status: 500, body: "nope")
    stub_request(:get, "https://www.gold-price-today.com/egypt/").to_return(status: 200, body: @fallback_html)

    result = @fetcher.fetch

    assert_equal "Gold Price Today", result.source
    assert_equal BigDecimal("6365"), result.quotes["24k"][:dealer_buy_price]
  end

  test "uses iSagha when the primary board is valid" do
    stub_request(:get, "https://market.isagha.com/").to_return(status: 200, body: @isagha_html)
    stub_request(:get, "https://www.gold-price-today.com/egypt/").to_raise("fallback should not be called")

    result = @fetcher.fetch

    assert_equal "iSagha", result.source
    assert_equal BigDecimal("6342.75"), result.quotes["24k"][:dealer_buy_price]
  end

  test "raises when every source fails validation" do
    stub_request(:get, "https://market.isagha.com/").to_return(status: 200, body: "<html></html>")
    stub_request(:get, "https://www.gold-price-today.com/egypt/").to_return(status: 200, body: "<html></html>")

    assert_raises(Gold::PriceFetcher::FetchError) { @fetcher.fetch }
  end
end
