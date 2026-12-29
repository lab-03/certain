class CashRunwaysController < ApplicationController
  before_action :require_non_guest!, only: :update

  def show
    load_runway
  end

  def update
    @setting = CashRunwaySetting.for(Current.family)
    @setting.assign_form(setting_params)

    if @setting.errors.empty? && @setting.save
      redirect_to cash_runway_path, notice: t(".success")
    else
      load_runway
      flash.now[:alert] = t(".failure")
      render :show, status: :unprocessable_entity
    end
  end

  private
    def load_runway
      @as_of = Date.current
      @setting ||= CashRunwaySetting.for(Current.family)
      @runway = CashRunway.new(user: Current.user, setting: @setting, as_of: @as_of)
      @breadcrumbs = [
        [ t("breadcrumbs.home"), root_path ],
        [ t("breadcrumbs.planning"), planning_path ],
        [ t("breadcrumbs.cash_runway"), nil ]
      ]
    end

    def setting_params
      params.require(:cash_runway_setting).permit(
        :safety_buffer,
        :monthly_income_override,
        :monthly_spending_override,
        :horizon_months,
        :continue_rent,
        excluded_category_ids: []
      )
    end
end
