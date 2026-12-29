require "test_helper"

class WindfallSplittersControllerTest < ActionDispatch::IntegrationTest
  setup do
    ensure_tailwind_build
    sign_in @user = users(:family_admin)
  end

  test "planning hub links to the windfall splitter" do
    get planning_path

    assert_response :success
    assert_includes response.body, "Windfall splitter"
    assert_includes response.body, windfall_splitter_path
  end

  test "shows an error for a non-numeric amount" do
    get windfall_splitter_path, params: { amount: "abc" }

    assert_response :success
    assert_includes response.body, "Amount must be a number"
    refute_includes response.body, "Suggested split"
  end

  test "shows a calculated split without changing the goal" do
    goal = goals(:vacation_italy)
    before = goal.current_balance

    get windfall_splitter_path, params: { amount: "1000" }

    assert_response :success
    assert_includes response.body, "Windfall splitter"
    assert_includes response.body, "Suggested split"
    assert_includes response.body, "does not change the goal balance"
    assert_equal before, goal.reload.current_balance
  end

  test "saves a valid split and goal" do
    patch windfall_splitter_path, params: {
      windfall_plan: {
        discretionary_percent: "25",
        goal_percent: "25",
        investments_percent: "50",
        goal_id: goals(:emergency_fund).id
      }
    }

    assert_redirected_to windfall_splitter_path(amount: nil)
    plan = WindfallPlan.find_by!(family: families(:dylan_family))
    assert_equal BigDecimal("25"), plan.discretionary_percent
    assert_equal goals(:emergency_fund).id, plan.goal_id
  end

  test "rejects percents that do not total 100" do
    patch windfall_splitter_path, params: {
      windfall_plan: {
        discretionary_percent: "10",
        goal_percent: "10",
        investments_percent: "10"
      }
    }

    assert_response :unprocessable_entity
    assert_includes response.body, "percents must total 100"
    assert_nil WindfallPlan.find_by(family: families(:dylan_family))
  end

  test "rejects a non-numeric percent" do
    patch windfall_splitter_path, params: {
      windfall_plan: {
        discretionary_percent: "abc",
        goal_percent: "30",
        investments_percent: "50"
      }
    }

    assert_response :unprocessable_entity
    assert_includes response.body, "must be a number"
  end

  test "rejects a goal from another family" do
    patch windfall_splitter_path, params: {
      windfall_plan: {
        discretionary_percent: "20",
        goal_percent: "30",
        investments_percent: "50",
        goal_id: SecureRandom.uuid
      }
    }

    assert_response :unprocessable_entity
    assert_nil WindfallPlan.find_by(family: families(:dylan_family))
  end

  test "guest cannot update the split" do
    guest = users(:family_member)
    guest.update!(role: :guest)
    sign_in guest

    patch windfall_splitter_path, params: {
      windfall_plan: {
        discretionary_percent: "20",
        goal_percent: "30",
        investments_percent: "50"
      }
    }

    assert_response :redirect
    assert_nil WindfallPlan.find_by(family: families(:dylan_family))
  end
end
