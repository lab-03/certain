class PropertyComparablesController < ApplicationController
  include PropertyAccountScoped

  before_action :set_property_account
  before_action :require_property_write!
  before_action :set_comparable, only: %i[update destroy]

  def create
    @property.comparables.create!(comparable_params)
    redirect_to_property_tab("overview", notice: t(".created"))
  rescue ActiveRecord::RecordInvalid => e
    redirect_to_property_tab("overview", alert: e.record.errors.full_messages.to_sentence)
  end

  def update
    @comparable.update!(comparable_params)
    redirect_to_property_tab("overview", notice: t(".updated"))
  rescue ActiveRecord::RecordInvalid => e
    redirect_to_property_tab("overview", alert: e.record.errors.full_messages.to_sentence)
  end

  def destroy
    @comparable.destroy!
    redirect_to_property_tab("overview", notice: t(".destroyed"))
  end

  def apply_valuation
    unless ActiveModel::Type::Boolean.new.cast(params[:confirm])
      redirect_to_property_tab("overview", alert: t(".confirm_required"))
      return
    end

    value = suggested_value
    if value.blank?
      redirect_to_property_tab("overview", alert: t(".no_suggested_value"))
      return
    end

    result = @account.set_current_balance(value)
    if result.success?
      redirect_to_property_tab("overview", notice: t(".applied"))
    else
      redirect_to_property_tab("overview", alert: result.error)
    end
  end

  private
    def set_comparable
      @comparable = @property.comparables.find(params[:id])
    end

    def comparable_params
      params.require(:property_comparable).permit(
        :price, :area_sqm, :finishing, :delivery_status, :delivery_date,
        :pricing_kind, :upfront_amount, :remaining_term_months, :source_url,
        :listed_on, :notes, :excluded
      )
    end

    def suggested_value
      comps = @property.market_comps
      params[:pricing_kind].to_s == "installment" ? comps.suggested_installment_value : comps.suggested_cash_value
    end
end
