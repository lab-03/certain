class PropertyRentReceiptsController < ApplicationController
  include PropertyAccountScoped

  before_action :set_property_account
  before_action :require_property_write!
  before_action :set_due

  def create
    raise ArgumentError, t(".cancelled") if @due.cancelled?

    receipt = @due.record_receipt!(
      amount: receipt_params[:amount],
      received_on: receipt_params[:received_on].presence || Date.current,
      notes: receipt_params[:notes],
      payment_method: receipt_params[:payment_method],
      reference_number: receipt_params[:reference_number]
    )
    attach_files(receipt)
    redirect_to_property_tab("rent", notice: t(".created"))
  rescue ArgumentError, ActiveRecord::RecordInvalid, PropertyAttachment::Upload::Invalid => e
    redirect_to_property_tab("rent", alert: e.message)
  end

  def destroy
    receipt = @due.receipts.find(params[:id])
    receipt.destroy!
    redirect_to_property_tab("rent", notice: t(".destroyed"))
  end

  private
    def set_due
      contract = @property.rent_contracts.find(params[:rent_contract_id])
      @due = contract.dues.find(params[:due_id])
    end

    def receipt_params
      params.require(:property_rent_receipt).permit(:amount, :received_on, :notes, :payment_method, :reference_number)
    end

    def attach_files(record)
      files = Array.wrap(params[:attachments]).compact_blank
      return if files.empty?

      PropertyAttachment::Upload.new(record).call(files, category: "receipts")
    end
end
