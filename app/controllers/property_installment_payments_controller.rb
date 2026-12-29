class PropertyInstallmentPaymentsController < ApplicationController
  include PropertyAccountScoped

  before_action :set_property_account
  before_action :require_property_write!
  before_action :set_installment

  def create
    payment = @installment.record_payment!(
      amount: payment_params[:amount],
      paid_on: payment_params[:paid_on].presence || Date.current,
      notes: payment_params[:notes],
      payment_method: payment_params[:payment_method],
      reference_number: payment_params[:reference_number],
      payee: payment_params[:payee]
    )
    attach_files(payment)
    redirect_to_property_tab("installments", notice: t(".created"))
  rescue ArgumentError, ActiveRecord::RecordInvalid, PropertyAttachment::Upload::Invalid => e
    redirect_to_property_tab("installments", alert: e.message)
  end

  def destroy
    payment = @installment.payments.find(params[:id])
    payment.destroy!
    redirect_to_property_tab("installments", notice: t(".destroyed"))
  end

  private
    def set_installment
      @installment = @property.installments.find(params[:installment_id])
    end

    def payment_params
      params.require(:property_installment_payment).permit(:amount, :paid_on, :notes, :payment_method, :reference_number, :payee)
    end

    def attach_files(record)
      files = Array.wrap(params[:attachments]).compact_blank
      return if files.empty?

      PropertyAttachment::Upload.new(record).call(files, category: "receipts")
    end
end
