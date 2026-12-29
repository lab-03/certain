class PropertyPurchaseContractsController < ApplicationController
  include PropertyAccountScoped

  before_action :set_property_account
  before_action :require_property_write!

  def create
    save_contract
  end

  def update
    save_contract
  end

  private
    def save_contract
      contract = @property.purchase_contract || @property.build_purchase_contract
      PropertyPurchaseContract.transaction do
        contract.update!(contract_params)
        sync_contractual_delivery_date!(contract)
      end
      redirect_to_property_tab("overview", notice: t(".saved"))
    rescue ActiveRecord::RecordInvalid, ArgumentError, Date::Error => e
      redirect_to_property_tab("overview", alert: error_message(e))
    end

    def sync_contractual_delivery_date!(contract)
      return if contract.contractual_delivery_date.blank?

      @property.update!(delivery_date: contract.contractual_delivery_date)
    end

    def contract_params
      permitted = params.require(:property_purchase_contract).permit(
        :contractual_delivery_date, :delivery_grace_period_days,
        :delay_compensation_kind, :delay_compensation_value, :delay_compensation_cap,
        :delay_compensation_terms, :late_payment_penalty_terms, :cancellation_triggers,
        :assignment_min_paid_percent, :assignment_transfer_fee,
        :assignment_requires_developer_approval, :assignment_developer_approved,
        :assignment_conditions, :handover_date, :notes
      )
      blank_to_nil(permitted)
    end

    def blank_to_nil(permitted)
      permitted.to_h.transform_values { |value| value.is_a?(String) && value.blank? ? nil : value }
    end

    def error_message(error)
      error.is_a?(ActiveRecord::RecordInvalid) ? error.record.errors.full_messages.to_sentence : error.message
    end
end
