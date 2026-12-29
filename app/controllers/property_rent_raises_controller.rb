class PropertyRentRaisesController < ApplicationController
  include PropertyAccountScoped

  before_action :set_property_account
  before_action :require_property_write!
  before_action :set_contract

  def create
    effective_on = parse_date(raise_params[:effective_on])
    @contract.apply_one_off_raise!(
      effective_on: effective_on,
      kind: raise_params[:kind],
      value: raise_params[:value],
      notes: raise_params[:notes]
    )
    redirect_to_property_tab("rent", notice: t(".created"))
  rescue ActiveRecord::RecordInvalid, ArgumentError, Date::Error => e
    redirect_to_property_tab("rent", alert: e.message)
  end

  private
    def set_contract
      @contract = @property.rent_contracts.find(params[:rent_contract_id])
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
