class PropertyRentContractsController < ApplicationController
  include PropertyAccountScoped

  before_action :set_property_account
  before_action :require_property_write!
  before_action :set_contract, only: %i[update destroy generate_schedule end_contract]

  def create
    contract = @property.rent_contracts.create!(contract_params.merge(status: contract_params[:status].presence || "active"))
    contract.generate_schedule! if contract.status == "active"
    attach_files(contract)
    redirect_to_property_tab("rent", notice: t(".created"))
  rescue ActiveRecord::RecordInvalid, PropertyAttachment::Upload::Invalid => e
    redirect_to_property_tab("rent", alert: e.message)
  end

  def update
    @contract.update!(contract_params)
    @contract.generate_schedule! if @contract.status == "active"
    redirect_to_property_tab("rent", notice: t(".updated"))
  rescue ActiveRecord::RecordInvalid => e
    redirect_to_property_tab("rent", alert: e.record.errors.full_messages.to_sentence)
  end

  def destroy
    @contract.destroy!
    redirect_to_property_tab("rent", notice: t(".destroyed"))
  end

  def generate_schedule
    @contract.generate_schedule!
    redirect_to_property_tab("rent", notice: t(".schedule_generated"))
  end

  def end_contract
    @contract.update!(status: "ended")
    redirect_to_property_tab("rent", notice: t(".ended"))
  end

  private
    def set_contract
      @contract = @property.rent_contracts.find(params[:id])
    end

    def contract_params
      params.require(:property_rent_contract).permit(
        :tenant_name, :tenant_email, :tenant_phone, :start_date, :end_date,
        :rent_amount, :payment_frequency, :annual_increase_percent, :security_deposit,
        :status, :notes
      )
    end

    def attach_files(record)
      files = Array.wrap(params[:attachments]).compact_blank
      return if files.empty?

      PropertyAttachment::Upload.new(record).call(files, category: params[:attachment_category].presence || "purchase_contract")
    end
end
