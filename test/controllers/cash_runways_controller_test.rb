require "test_helper"

class CashRunwaysControllerTest < ActionDispatch::IntegrationTest
  setup do
    ensure_tailwind_build
    sign_in @user = users(:family_admin)
  end

  test "planning hub links to cash runway" do
    get planning_path

    assert_response :success
    assert_includes response.body, "Planning"
    assert_includes response.body, "Cash runway"
    assert_includes response.body, cash_runway_path
  end

  test "shows the cash runway forecast" do
    get cash_runway_path

    assert_response :success
    assert_includes response.body, "Cash runway"
    assert_includes response.body, "Projected cash by month"
    assert_includes response.body, "Assumptions"
    assert_includes response.body, "Forecast only"
    assert_includes response.body, "Categories already in the property forecast"
    refute_select "select[name='cash_runway_setting[currency]']"
    assert_select "table th", text: "Ending cash"
    assert_select "table th", text: "Status"
  end

  test "saves valid settings" do
    rent = categories(:income)

    patch cash_runway_path, params: {
      cash_runway_setting: {
        safety_buffer: "250",
        monthly_income_override: "4000",
        monthly_spending_override: "",
        horizon_months: 24,
        continue_rent: "1",
        excluded_category_ids: [ "", rent.id ]
      }
    }

    assert_redirected_to cash_runway_path
    setting = CashRunwaySetting.find_by!(family: families(:dylan_family))
    assert_equal BigDecimal("250"), setting.safety_buffer
    assert_equal BigDecimal("4000"), setting.monthly_income_override
    assert_nil setting.monthly_spending_override
    assert_equal 24, setting.horizon_months
    assert setting.continue_rent?
    assert_equal [ rent.id ], setting.excluded_category_ids
  end

  test "rejects non-numeric overrides" do
    patch cash_runway_path, params: {
      cash_runway_setting: {
        safety_buffer: "abc",
        monthly_income_override: "nope",
        horizon_months: 12
      }
    }

    assert_response :unprocessable_entity
    assert_includes response.body, "must be a number"
    assert_nil CashRunwaySetting.find_by(family: families(:dylan_family))
  end

  test "rejects an invalid horizon" do
    patch cash_runway_path, params: {
      cash_runway_setting: {
        safety_buffer: "0",
        horizon_months: 6
      }
    }

    assert_response :unprocessable_entity
    assert_nil CashRunwaySetting.find_by(family: families(:dylan_family))
  end

  test "rejects a negative safety buffer" do
    patch cash_runway_path, params: {
      cash_runway_setting: {
        safety_buffer: "-10",
        horizon_months: 12
      }
    }

    assert_response :unprocessable_entity
  end

  test "rejects a category from another family" do
    other = families(:empty).categories.create!(name: "Secret", color: "#6172F3", lucide_icon: "home")

    patch cash_runway_path, params: {
      cash_runway_setting: {
        safety_buffer: "0",
        horizon_months: 12,
        excluded_category_ids: [ other.id ]
      }
    }

    assert_response :unprocessable_entity
    assert_nil CashRunwaySetting.find_by(family: families(:dylan_family))
  end

  test "does not leak another family's cash accounts" do
    other_family = families(:empty)
    other_family.accounts.create!(
      name: "Secret cash",
      accountable: Depository.create!,
      balance: 12345,
      currency: "USD",
      owner: users(:empty)
    )

    get cash_runway_path

    assert_response :success
    refute_includes response.body, "Secret cash"
  end

  test "guest cannot update settings" do
    guest = users(:family_member)
    guest.update!(role: :guest)
    sign_in guest

    patch cash_runway_path, params: {
      cash_runway_setting: { safety_buffer: "10", horizon_months: 12 }
    }

    assert_response :redirect
    assert_nil CashRunwaySetting.find_by(family: families(:dylan_family))
  end
end
