class PropertyRentContractsController < ApplicationController
  include PropertyAccountScoped

  before_action :set_property_account
  before_action :require_property_write!
  before_action :set_contract, only: %i[update destroy generate_schedule end_contract renew]

  def create
    contract = @property.rent_contracts.create!(contract_params.merge(status: contract_params[:status].presence || "active"))
    contract.generate_schedule! if contract.status == "active"
    attach_files(contract)
    redirect_to_property_tab("rent", notice: t(".created"))
  rescue ActiveRecord::RecordInvalid, PropertyAttachment::Upload::Invalid => e
    redirect_to_property_tab("rent", alert: e.message)
  end

  def update
    @contract.assign_attributes(contract_params)
    if @contract.receipted_period_conflict?
      redirect_to_property_tab("rent", alert: t(".receipted_overlap"))
      return
    end
    if @contract.renewal_dates_overlap?
      redirect_to_property_tab("rent", alert: t(".chain_overlap"))
      return
    end

    @contract.save!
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

  def renew
    @contract.renew!(
      start_date: renew_params[:start_date],
      end_date: renew_params[:end_date],
      rent_amount: renew_params[:rent_amount],
      annual_increase_percent: renew_params[:annual_increase_percent],
      raise_kind: renew_params[:raise_kind],
      raise_value: renew_params[:raise_value],
      raise_interval_months: renew_params[:raise_interval_months]
    )
    redirect_to_property_tab("rent", notice: t(".renewed"))
  rescue ActiveRecord::RecordInvalid, ArgumentError, Date::Error => e
    redirect_to_property_tab("rent", alert: e.message)
  end

  def end_contract
    @contract.end_early!(termination_date: params[:termination_date].presence || Date.current)
    redirect_to_property_tab("rent", notice: t(".ended"))
  rescue ArgumentError, Date::Error => e
    redirect_to_property_tab("rent", alert: e.message)
  end

  private
    def set_contract
      @contract = @property.rent_contracts.find(params[:id])
    end

    def contract_params
      params.require(:property_rent_contract).permit(
        :tenant_name, :tenant_email, :tenant_phone, :start_date, :end_date,
        :rent_amount, :payment_frequency, :annual_increase_percent, :security_deposit,
        :status, :notes, :raise_kind, :raise_value, :raise_interval_months
      )
    end

    def renew_params
      params.require(:property_rent_contract).permit(
        :start_date, :end_date, :rent_amount, :annual_increase_percent,
        :raise_kind, :raise_value, :raise_interval_months
      )
    end

    def attach_files(record)
      files = Array.wrap(params[:attachments]).compact_blank
      return if files.empty?

      PropertyAttachment::Upload.new(record).call(files, category: params[:attachment_category].presence || "purchase_contract")
    end
end
