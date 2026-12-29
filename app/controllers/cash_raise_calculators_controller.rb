class CashRaiseCalculatorsController < ApplicationController
  before_action :require_non_guest!, only: :update

  def show
    load_calculator
  end

  def update
    @calculator = CashRaiseCalculator.new(user: Current.user, **calculator_query)
    @calculator.save_sources!(source_rows, accessible_account_ids: accessible_account_ids)
    redirect_to cash_raise_calculator_path(calculator_query), notice: t(".success")
  rescue ActiveRecord::RecordInvalid => error
    @source_errors = error.record.errors
    load_calculator
    flash.now[:alert] = t(".failure")
    render :show, status: :unprocessable_entity
  end

  private
    def load_calculator
      @as_of = Date.current
      @calculator ||= CashRaiseCalculator.new(user: Current.user, as_of: @as_of, **calculator_query)
      @calculator.needed_amount
      @calculator.needed_by
      @sources = @calculator.sources
      @breadcrumbs = [
        [ t("breadcrumbs.home"), root_path ],
        [ t("breadcrumbs.planning"), planning_path ],
        [ t("breadcrumbs.cash_raise_calculator"), nil ]
      ]
    end

    def calculator_query
      { amount: params[:amount], needed_by: params[:needed_by] }
    end

    def source_rows
      nested_rows(params[:cash_raise_sources]).map do |row|
        row.permit(:spread_percent, :fixed_fee, :settlement_days, :excluded).merge(account_id: row[:account_id])
      end
    end

    def nested_rows(raw)
      return [] if raw.blank?
      return raw if raw.is_a?(Array)

      raw.respond_to?(:values) ? raw.values : Array(raw)
    end

    def accessible_account_ids
      Current.user.finance_accounts.visible.included_in_reports.pluck(:id)
    end
end
