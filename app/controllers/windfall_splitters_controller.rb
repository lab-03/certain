class WindfallSplittersController < ApplicationController
  before_action :require_non_guest!, only: :update

  def show
    load_splitter
  end

  def update
    @plan = WindfallPlan.for(Current.family)
    @plan.assign_form(plan_params)

    if @plan.errors.empty? && @plan.save
      redirect_to windfall_splitter_path(amount: params[:amount]), notice: t(".success")
    else
      load_splitter
      flash.now[:alert] = t(".failure")
      render :show, status: :unprocessable_entity
    end
  end

  private
    def load_splitter
      @as_of = Date.current
      @plan ||= WindfallPlan.for(Current.family)
      @splitter = WindfallSplitter.new(user: Current.user, plan: @plan, as_of: @as_of, amount: params[:amount])
      @breadcrumbs = [
        [ t("breadcrumbs.home"), root_path ],
        [ t("breadcrumbs.planning"), planning_path ],
        [ t("breadcrumbs.windfall_splitter"), nil ]
      ]
    end

    def plan_params
      params.require(:windfall_plan).permit(
        :discretionary_percent,
        :goal_percent,
        :investments_percent,
        :goal_id
      )
    end
end
