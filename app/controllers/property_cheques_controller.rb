class PropertyChequesController < ApplicationController
  include PropertyAccountScoped

  before_action :set_property_account
  before_action :require_property_write!
  before_action :set_cheque, only: %i[update destroy]

  def create
    cheque = @property.cheques.create!(cheque_params)
    attach_payment_installment(cheque)
    redirect_to_property_tab("installments", notice: t(".created"))
  rescue ActiveRecord::RecordInvalid, ArgumentError => e
    redirect_to_property_tab("installments", alert: error_message(e))
  end

  def update
    if replacement_id.present?
      replacement = @property.cheques.find(replacement_id)
      @cheque.replace_with!(replacement, notes: cheque_params[:notes])
    elsif cheque_params[:status].present? && cheque_params[:status] != @cheque.status
      @cheque.update!(cheque_params.except(:status))
      @cheque.transition_to!(cheque_params[:status], notes: cheque_params[:notes])
    else
      @cheque.update!(cheque_params.except(:status))
    end
    redirect_to_property_tab("installments", notice: t(".updated"))
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotFound, ArgumentError => e
    redirect_to_property_tab("installments", alert: error_message(e))
  end

  def destroy
    @cheque.destroy!
    redirect_to_property_tab("installments", notice: t(".destroyed"))
  end

  private
    def set_cheque
      @cheque = @property.cheques.find(params[:id])
    end

    def cheque_params
      params.require(:property_cheque).permit(
        :property_installment_id, :property_installment_payment_id,
        :number, :bank, :amount, :due_date, :status, :notes
      )
    end

    def replacement_id
      params.dig(:property_cheque, :replacement_cheque_id).presence
    end

    def attach_payment_installment(cheque)
      return if cheque.property_installment_id.present? || cheque.property_installment_payment.nil?

      cheque.update!(property_installment: cheque.property_installment_payment.property_installment)
    end

    def error_message(error)
      error.respond_to?(:record) ? error.record.errors.full_messages.to_sentence : error.message
    end
end
