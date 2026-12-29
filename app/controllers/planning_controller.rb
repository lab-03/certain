class PlanningController < ApplicationController
  def show
    @as_of = Date.current
    @setting = CashRunwaySetting.for(Current.family)
    @runway = CashRunway.new(user: Current.user, setting: @setting, as_of: @as_of)
    @breadcrumbs = [ [ t("breadcrumbs.home"), root_path ], [ t("breadcrumbs.planning"), nil ] ]
  end
end
