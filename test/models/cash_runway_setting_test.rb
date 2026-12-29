require "test_helper"

class CashRunwaySettingTest < ActiveSupport::TestCase
  setup do
    @family = families(:dylan_family)
    @setting = CashRunwaySetting.for(@family)
  end

  test "for does not persist a row" do
    assert_no_difference "CashRunwaySetting.count" do
      CashRunwaySetting.for(@family)
    end
    refute @setting.persisted?
  end

  test "assign_form refuses non-numeric money" do
    @setting.assign_form(safety_buffer: "abc", monthly_income_override: "12.5")

    assert @setting.errors[:safety_buffer].any?
    assert_equal BigDecimal("12.5"), @setting.monthly_income_override
  end

  test "assign_form rejects a category from another family" do
    other = families(:empty).categories.create!(name: "Other rent", color: "#6172F3", lucide_icon: "home")
    @setting.assign_form(excluded_category_ids: [ other.id ])

    refute @setting.valid?
    assert @setting.errors[:excluded_category_ids].any?
  end

  test "blank overrides stay derived" do
    @setting.assign_form(monthly_income_override: "", monthly_spending_override: "")

    assert_nil @setting.monthly_income_override
    assert_nil @setting.monthly_spending_override
  end
end
