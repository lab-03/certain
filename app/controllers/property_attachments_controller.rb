class PropertyAttachmentsController < ApplicationController
  include PropertyAccountScoped

  before_action :set_property_account
  before_action :set_attachable
  before_action :set_attachment, only: %i[show destroy]
  before_action :set_permissions, only: %i[create destroy]

  def show
    disposition = params[:disposition] == "attachment" ? "attachment" : "inline"
    redirect_to rails_blob_url(@attachment.file, disposition: disposition)
  end

  def create
    unless @can_upload
      redirect_back_or_to account_path(@account), alert: t("accounts.not_authorized")
      return
    end

    files = Array.wrap(params[:attachments] || params[:attachment]).compact_blank
    PropertyAttachment::Upload.new(@attachable).call(files, category: params[:category].presence || "other")
    message = files.one? ? t("property_attachments.uploaded_one") : t("property_attachments.uploaded_many", count: files.size)
    redirect_back_or_to account_path(@account, tab: params[:tab].presence || "documents"), notice: message
  rescue PropertyAttachment::Upload::Invalid => e
    redirect_back_or_to account_path(@account, tab: params[:tab].presence || "documents"), alert: e.message
  end

  def destroy
    unless @can_delete
      redirect_back_or_to account_path(@account), alert: t("accounts.not_authorized")
      return
    end

    @attachment.destroy!
    redirect_back_or_to account_path(@account, tab: params[:tab].presence || "documents"), notice: t("property_attachments.deleted")
  end

  private
    def set_attachable
      @attachable = find_attachable
      raise ActiveRecord::RecordNotFound if @attachable.nil?
    end

    def find_attachable
      type = params[:attachable_type].presence || "Property"
      id = params[:attachable_id].presence
      case type
      when "Property"
        @property
      when "PropertyInstallment"
        @property.installments.find(id)
      when "PropertyInstallmentPayment"
        PropertyInstallmentPayment.joins(:property_installment).find_by!(id: id, property_installments: { property_id: @property.id })
      when "PropertyRentContract"
        @property.rent_contracts.find(id)
      when "PropertyRentDue"
        PropertyRentDue.joins(:property_rent_contract).find_by!(id: id, property_rent_contracts: { property_id: @property.id })
      when "PropertyRentReceipt"
        PropertyRentReceipt.joins(property_rent_due: :property_rent_contract).find_by!(id: id, property_rent_contracts: { property_id: @property.id })
      when "PropertyExpense"
        @property.expenses.find(id)
      when "PropertyDeveloperReceipt"
        @property.developer_receipts.find(id)
      end
    end

    def set_attachment
      @attachment = PropertyAttachment.find(params[:id])
      raise ActiveRecord::RecordNotFound unless attachment_belongs_to_property?(@attachment)
    end

    def attachment_belongs_to_property?(attachment)
      attachment.property&.id == @property.id
    end

    def set_permissions
      policy = AccountPolicy.new(Current.user, @account)
      @can_upload = policy.annotate?
      @can_delete = policy.update?
    end
end
