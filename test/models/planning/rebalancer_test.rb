require "test_helper"

class Planning::RebalancerTest < ActiveSupport::TestCase
  test "directs new money to the underweight bucket without selling" do
    rows = Planning::Rebalancer.new(
      buckets: [
        { key: "eq", name: "Equities", current: 80, target_percent: 50 },
        { key: "gold", name: "Gold", current: 20, target_percent: 50 }
      ],
      contribution: 20,
      currency: "USD"
    ).rows

    assert_equal BigDecimal("0"), rows.find { |row| row.key == "eq" }.amount
    assert_equal BigDecimal("20"), rows.find { |row| row.key == "gold" }.amount
    assert_equal BigDecimal("20"), rows.sum(&:amount)
  end

  test "splits leftover contribution by target after filling shortfalls" do
    rows = Planning::Rebalancer.new(
      buckets: [
        { key: "eq", name: "Equities", current: 70, target_percent: 60 },
        { key: "gold", name: "Gold", current: 30, target_percent: 40 }
      ],
      contribution: 50,
      currency: "USD"
    ).rows

    assert_equal BigDecimal("50"), rows.sum(&:amount)
    assert rows.all? { |row| row.amount >= 0 }
  end

  test "does not give a cent to an overweight bucket when rounding the shortfall split" do
    rows = Planning::Rebalancer.new(
      buckets: [
        { key: "eq", name: "Equities", current: 6000, target_percent: 60 },
        { key: "crypto", name: "Crypto", current: 2000, target_percent: 25 },
        { key: "gold", name: "Gold", current: 1000, target_percent: 15 }
      ],
      contribution: 500,
      currency: "USD"
    ).rows

    equities = rows.find { |row| row.key == "eq" }
    assert_equal BigDecimal("0"), equities.amount
    assert rows.all? { |row| row.amount >= 0 }
    assert_equal BigDecimal("500"), rows.sum(&:amount)
  end
end
