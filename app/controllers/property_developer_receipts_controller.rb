class PropertyDeveloperReceiptsController < ApplicationController
  include PropertyAccountScoped

  before_action :set_property_account
  before_action :require_property_write!
  before_action :set_receipt, only: :destroy

  def create
    receipt = @property.developer_receipts.create!(receipt_params)
    attach_files(receipt)
    redirect_to_property_tab("installments", notice: t(".created"))
  rescue ActiveRecord::RecordInvalid, PropertyAttachment::Upload::Invalid => e
    redirect_to_property_tab("installments", alert: error_message(e))
  end

  def destroy
    @receipt.destroy!
    redirect_to_property_tab("installments", notice: t(".destroyed"))
  end

  private
    def set_receipt
      @receipt = @property.developer_receipts.find(params[:id])
    end

    def receipt_params
      params.require(:property_developer_receipt).permit(
        :property_installment_id, :property_cheque_id, :number, :received_on, :amount, :notes
      )
    end

    def attach_files(record)
      files = Array.wrap(params[:attachments].presence || params.dig(:property_developer_receipt, :attachments)).compact_blank
      return if files.empty?

      PropertyAttachment::Upload.new(record).call(files, category: "receipts")
    end

    def error_message(error)
      error.respond_to?(:record) ? error.record.errors.full_messages.to_sentence : error.message
    end
end
