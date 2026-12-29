class PropertyRentRaisesController < ApplicationController
  include PropertyAccountScoped

  before_action :set_property_account
  before_action :require_property_write!
  before_action :set_contract
  before_action :set_raise, only: :destroy

  def create
    effective_on = parse_date(raise_params[:effective_on])
    @contract.apply_one_off_raise!(
      effective_on: effective_on,
      kind: raise_params[:kind],
      value: raise_params[:value],
      notes: raise_params[:notes]
    )
    redirect_to_property_tab("rent", notice: t(".created"))
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique, ArgumentError, Date::Error => e
    redirect_to_property_tab("rent", alert: e.message)
  end

  def destroy
    @contract.remove_one_off_raise!(@rent_raise)
    redirect_to_property_tab("rent", notice: t(".destroyed"))
  rescue ArgumentError => e
    redirect_to_property_tab("rent", alert: e.message)
  end

  private
    def set_contract
      @contract = @property.rent_contracts.find(params[:rent_contract_id])
    end

    def set_raise
      @rent_raise = @contract.rent_raises.find(params[:id])
    end

    def raise_params
      params.require(:property_rent_raise).permit(:effective_on, :kind, :value, :notes)
    end

    def parse_date(value)
      Date.iso8601(value.to_s)
    rescue Date::Error
      raise ArgumentError, I18n.t("property_rent_raises.create.invalid_date")
    end
end
