require "test_helper"

class Planning::PercentSplitTest < ActiveSupport::TestCase
  test "splits add up exactly after rounding" do
    amounts = Planning::PercentSplit.call(100, [ 50, 30, 20 ], "USD")

    assert_equal [ BigDecimal("50"), BigDecimal("30"), BigDecimal("20") ], amounts
    assert_equal BigDecimal("100"), amounts.sum
  end

  test "remainder cents stay with the split" do
    amounts = Planning::PercentSplit.call(BigDecimal("10.00"), [ 33.33, 33.33, 33.34 ], "USD")

    assert_equal BigDecimal("10.00"), amounts.sum
    assert amounts.all? { |amount| amount == amount.round(2) }
  end
end
