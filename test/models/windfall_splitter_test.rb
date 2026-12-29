require "test_helper"

class WindfallSplitterTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @family = families(:dylan_family)
    @goal = goals(:vacation_italy)
  end

  test "splits a windfall and does not change the goal balance" do
    plan = WindfallPlan.for(@family)
    plan.assign_form(
      discretionary_percent: "20",
      goal_percent: "30",
      investments_percent: "50",
      goal_id: @goal.id
    )
    plan.save!

    before = @goal.reload.current_balance
    splitter = WindfallSplitter.new(user: @user, plan: plan, amount: "1000")
    result = splitter.result

    assert_equal BigDecimal("200"), result.discretionary
    assert_equal BigDecimal("300"), result.goal
    assert_equal BigDecimal("500"), result.investments
    assert_equal BigDecimal("1000"), result.discretionary + result.goal + result.investments
    assert_equal before, @goal.reload.current_balance
  end

  test "records an error for a non-numeric amount" do
    splitter = WindfallSplitter.new(user: @user, amount: "abc")

    assert_equal :not_a_number, splitter.amount_error
    assert_nil splitter.source_amount
    assert_nil splitter.result
  end

  test "rejects percents that do not total 100" do
    plan = WindfallPlan.for(@family)
    plan.assign_form(discretionary_percent: "10", goal_percent: "10", investments_percent: "10")

    refute plan.save
    assert_includes plan.errors.full_messages.join, "100"
  end

  test "rejects a goal from another family" do
    plan = WindfallPlan.for(@family)
    plan.assign_form(
      discretionary_percent: "20",
      goal_percent: "30",
      investments_percent: "50",
      goal_id: SecureRandom.uuid
    )

    refute plan.save
    assert plan.errors[:goal_id].any?
  end
end
