# Splits one-off income across discretionary spending, a goal, and investments.
# Never changes goal balances or creates ledger transactions.
class WindfallSplitter
  AMOUNT_FORMAT = /\A\d+(\.\d+)?\z/

  Result = Data.define(:discretionary, :goal, :investments, :goal_record, :investment_plan)

  attr_reader :user, :family, :plan, :as_of

  def initialize(user:, plan: nil, as_of: Date.current, amount: nil)
    @user = user
    @family = user.family
    @plan = plan || WindfallPlan.for(family)
    @as_of = as_of
    @typed_amount = amount
  end

  def currency
    family.currency
  end

  def source_amount
    @source_amount ||= parse_typed_amount
  end

  def amount_error
    source_amount
    @amount_error
  end

  def result
    return if source_amount.nil?

    amounts = Planning::PercentSplit.call(
      source_amount,
      [ plan.discretionary_percent, plan.goal_percent, plan.investments_percent ],
      currency
    )

    Result.new(
      discretionary: amounts[0],
      goal: amounts[1],
      investments: amounts[2],
      goal_record: visible_goal,
      investment_plan: TargetAllocation.new(user: user, as_of: as_of).contribution_plan(amounts[2])
    )
  end

  def selectable_goals
    family.goals.where.not(state: %w[completed archived]).order(:name)
  end

  private
    def parse_typed_amount
      return if @typed_amount.blank?

      raw = @typed_amount.to_s.strip
      unless raw.match?(AMOUNT_FORMAT)
        @amount_error = :not_a_number
        return
      end

      amount = raw.to_d
      if amount <= 0
        @amount_error = :greater_than_zero
        return
      end

      Planning::Money.round(amount, currency)
    end

    def visible_goal
      return if plan.goal_id.blank?

      selectable_goals.find_by(id: plan.goal_id) || family.goals.find_by(id: plan.goal_id)
    end
end
