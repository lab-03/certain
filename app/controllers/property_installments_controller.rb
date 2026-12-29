class PropertyInstallmentsController < ApplicationController
  include PropertyAccountScoped

  before_action :set_property_account
  before_action :require_property_write!
  before_action :set_installment, only: %i[update destroy]

  def create
    @property.installments.create!(installment_params.merge(kind: installment_params[:kind].presence || "one_off"))
    redirect_to_property_tab("installments", notice: t(".created"))
  rescue ActiveRecord::RecordInvalid => e
    redirect_to_property_tab("installments", alert: e.record.errors.full_messages.to_sentence)
  end

  def update
    attrs = installment_params
    if attrs[:amount].present? && attrs[:amount].to_d < @installment.paid_amount.to_d
      redirect_to_property_tab("installments", alert: t(".amount_below_paid"))
      return
    end

    @installment.update!(attrs)
    redirect_to_property_tab("installments", notice: t(".updated"))
  rescue ActiveRecord::RecordInvalid => e
    redirect_to_property_tab("installments", alert: e.record.errors.full_messages.to_sentence)
  end

  def destroy
    if @installment.payments.any?
      redirect_to_property_tab("installments", alert: t(".cannot_delete_paid"))
      return
    end

    @installment.destroy!
    redirect_to_property_tab("installments", notice: t(".destroyed"))
  end

  private
    def set_installment
      @installment = @property.installments.find(params[:id])
    end

    def installment_params
      params.require(:property_installment).permit(:kind, :label, :due_date, :amount, :notes)
    end
end
