class PropertyDeveloperChargesController < ApplicationController
  include PropertyAccountScoped

  before_action :set_property_account
  before_action :require_property_write!
  before_action :set_charge, only: %i[destroy]

  def create
    PropertyDeveloperCharge.transaction do
      charge = @property.developer_charges.create!(charge_params)
      charge.adopt_existing_or_generate!
    end
    redirect_to_property_tab("installments", notice: t(".created"))
  rescue ActiveRecord::RecordInvalid, ArgumentError => e
    redirect_to_property_tab("installments", alert: error_message(e))
  end

  def destroy
    @charge.destroy_if_unpaid!
    redirect_to_property_tab("installments", notice: t(".destroyed"))
  rescue ArgumentError => e
    redirect_to_property_tab("installments", alert: e.message)
  end

  private
    def set_charge
      @charge = @property.developer_charges.find(params[:id])
    end

    def charge_params
      params.require(:property_developer_charge).permit(
        :kind, :label, :amount, :due_date, :frequency, :installment_count,
        :start_date, :grace_period_days, :payee, :notes
      )
    end

    def error_message(error)
      error.is_a?(ActiveRecord::RecordInvalid) ? error.record.errors.full_messages.to_sentence : error.message
    end
end
