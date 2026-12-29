class InflationReturnsController < ApplicationController
  before_action :require_non_guest!, only: %i[update destroy_observation]

  def show
    load_report
  end

  def update
    if observation_params?
      @report = build_report
      @report.add_observation!(observation_params)
      redirect_to inflation_return_path(period_query), notice: t(".observation_saved")
    else
      @report = build_report
      @report.save_annual_rate!(params[:annual_rate])
      redirect_to inflation_return_path(period_query), notice: t(".rate_saved")
    end
  rescue ActiveRecord::RecordInvalid => error
    @observation_errors = error.record.errors
    load_report
    flash.now[:alert] = t(".failure")
    render :show, status: :unprocessable_entity
  end

  def destroy_observation
    build_report.destroy_observation!(params[:id])
    redirect_to inflation_return_path(period_query), notice: t(".observation_removed")
  end

  private
    def load_report
      @as_of = Date.current
      @report ||= build_report
      @setting = @report.setting
      @observations = @report.observations
      @breadcrumbs = [
        [ t("breadcrumbs.home"), root_path ],
        [ t("breadcrumbs.planning"), planning_path ],
        [ t("breadcrumbs.inflation_return"), nil ]
      ]
    end

    def build_report
      ReturnsAfterInflation.new(user: Current.user, start_on: params[:start_on], end_on: params[:end_on], as_of: Date.current)
    end

    def period_query
      { start_on: params[:start_on], end_on: params[:end_on] }.compact_blank
    end

    def observation_params?
      params[:inflation_observation].present?
    end

    def observation_params
      params.require(:inflation_observation).permit(:observed_on, :index_value, :source_note)
    end
end
