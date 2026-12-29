class PlanningController < ApplicationController
  def show
    @as_of = Date.current
    @setting = CashRunwaySetting.for(Current.family)
    @runway = CashRunway.new(user: Current.user, setting: @setting, as_of: @as_of)
    @payday = PaydayAllocator.new(user: Current.user, as_of: @as_of)
    @allocation = TargetAllocation.new(user: Current.user, as_of: @as_of)
    @windfall = WindfallPlan.for(Current.family)
    @cash_raise = CashRaiseCalculator.new(user: Current.user, as_of: @as_of)
    @inflation_returns = ReturnsAfterInflation.new(user: Current.user, as_of: @as_of)
    @breadcrumbs = [ [ t("breadcrumbs.home"), root_path ], [ t("breadcrumbs.planning"), nil ] ]
  end
end
