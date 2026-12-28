class GoldAssetAttachmentsController < ApplicationController
  before_action :set_account
  before_action :set_attachment, only: [ :show, :destroy ]
  before_action :set_permissions, only: [ :create, :destroy ]

  def show
    disposition = params[:disposition] == "attachment" ? "attachment" : "inline"
    redirect_to rails_blob_url(@attachment, disposition: disposition)
  end

  def create
    unless @can_upload
      redirect_back_or_to account_path(@account), alert: t("accounts.not_authorized")
      return
    end

    files = Array.wrap(params[:attachments] || params[:attachment]).compact_blank
    GoldAsset::AttachmentUpload.new(@gold_asset).call(files)
    message = files.one? ? t("gold_assets.attachments.uploaded_one") : t("gold_assets.attachments.uploaded_many", count: files.size)
    respond_to do |format|
      format.html { redirect_back_or_to account_path(@account, tab: "overview"), notice: message }
      format.turbo_stream { flash.now[:notice] = message }
    end
  rescue GoldAsset::AttachmentUpload::Invalid => e
    message = e.is_a?(GoldAsset::AttachmentUpload::InvalidFile) ? t("gold_assets.attachments.failed_upload", error: e.message) : e.message
    respond_to do |format|
      format.html { redirect_back_or_to account_path(@account, tab: "overview"), alert: message }
      format.turbo_stream { flash.now[:alert] = message }
    end
  rescue => e
    log_attachment_failure(e)
    respond_to do |format|
      format.html { redirect_back_or_to account_path(@account, tab: "overview"), alert: t("gold_assets.attachments.upload_failed") }
      format.turbo_stream { flash.now[:alert] = t("gold_assets.attachments.upload_failed") }
    end
  end

  def destroy
    unless @can_delete
      redirect_back_or_to account_path(@account), alert: t("accounts.not_authorized")
      return
    end

    @gold_asset.purge_attachment(@attachment)
    message = t("gold_assets.attachments.attachment_deleted")
    respond_to do |format|
      format.html { redirect_back_or_to account_path(@account, tab: "overview"), notice: message }
      format.turbo_stream { flash.now[:notice] = message }
    end
  rescue => e
    log_attachment_failure(e)
    respond_to do |format|
      format.html { redirect_back_or_to account_path(@account, tab: "overview"), alert: t("gold_assets.attachments.delete_failed") }
      format.turbo_stream { flash.now[:alert] = t("gold_assets.attachments.delete_failed") }
    end
  end

  private
    def log_attachment_failure(error)
      logger.error "Gold asset attachment #{action_name} failed: #{error.class}\n#{Rails.backtrace_cleaner.clean(error.backtrace).join("\n")}"
    end

    def set_account
      @account = Current.user.accessible_accounts.find(params[:gold_asset_id])
      raise ActiveRecord::RecordNotFound unless @account.accountable_type == "GoldAsset"

      @gold_asset = @account.accountable
    end

    def set_attachment
      @attachment = @gold_asset.attachments.find(params[:id])
    end

    def set_permissions
      policy = AccountPolicy.new(Current.user, @account)
      @can_upload = policy.annotate?
      @can_delete = policy.update?
    end
end
