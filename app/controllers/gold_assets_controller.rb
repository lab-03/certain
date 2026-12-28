class GoldAssetsController < ApplicationController
  include AccountableResource

  before_action :set_manageable_account, only: %i[edit update refresh_valuation]

  permitted_accountable_attributes(
    :id, :subtype, :karat, :weight_grams, :coin_quantity, :purchase_price_per_gram,
    :workmanship_fees, :purchase_date, :auto_update, :manual_buy_price, :manual_sell_price, :notes,
    :zakat_exempt, :hawl_start_date
  )

  def new
    @account = Current.family.accounts.build(
      currency: GoldAsset::CURRENCY,
      accountable: GoldAsset.new(purchase_date: Date.current, auto_update: true, workmanship_fees: 0)
    )
  end

  def create
    opening_balance_date = purchase_date_from_params || Date.current
    Account.transaction do
      @account = Current.family.accounts.build(gold_account_create_attributes)
      gold_asset = @account.accountable
      gold_asset.purchase_date ||= opening_balance_date
      apply_computed_balances(@account, gold_asset, opening_balance_date)
      @account.save!
      persist_opening_and_current_balances(@account, gold_asset, opening_balance_date)
      attach_submitted_files(gold_asset)
      @account.lock_saved_attributes!
    end
    apply_logo_choice

    return_path = safe_return_to(account_params[:return_to]) || session.delete(:return_to).presence || @account
    redirect_to return_path,
                notice: t("accounts.create.success", type: accountable_type.name.underscore.humanize)
  rescue ActiveRecord::RecordInvalid => e
    @account = if e.record.is_a?(Account)
      e.record
    else
      e.record.try(:account) || rebuilt_account_from_submission
    end
    @account.currency = GoldAsset::CURRENCY
    @error_message = e.record.errors.full_messages.join(", ").presence || e.message
    set_link_options
    render :new, status: :unprocessable_entity
  rescue GoldAsset::AttachmentUpload::Invalid => e
    @account ||= rebuilt_account_from_submission
    @error_message = e.message
    set_link_options
    render :new, status: :unprocessable_entity
  end

  def update
    update_params = account_params.except(:return_to, :balance, :opening_balance_date, :cost_basis_method, :currency)
    update_params[:logo_selection] = "automatic" if account_params[:logo].present?
    @account.logo_chosen = logo_chosen?

    saved = with_account_update_lock do
      Account.transaction(requires_new: true) do
        @account.assign_attributes(update_params)
        @account.currency = GoldAsset::CURRENCY
        gold_asset = @account.accountable
        refresh_manual_or_auto_balance(@account, gold_asset)

        unless Account.no_touching { @account.save }
          @error_message = @account.errors.full_messages.join(", ")
          raise ActiveRecord::Rollback
        end

        Account.no_touching { @account.lock_saved_attributes! }
        @account.touch
        true
      rescue ActiveRecord::RecordInvalid => e
        @error_message = e.record.errors.full_messages.join(", ").presence || e.message
        raise ActiveRecord::Rollback
      end
    end

    unless saved
      render :edit, status: :unprocessable_entity
      return
    end

    apply_logo_choice
    @account_updated = true

    notice = t("accounts.update.success", type: accountable_type.name.underscore.humanize)
    respond_to do |format|
      format.html { redirect_back_or_to account_path(@account), notice: notice }
      format.turbo_stream do
        flash[:notice] = notice
        render turbo_stream: turbo_stream.action(:redirect, url_from(request.referer) || account_path(@account))
      end
    end
  end

  def refresh_valuation
    unless SyncEgyptianGoldPricesJob.refresh_allowed?
      redirect_back_or_to account_path(@account), alert: t(".throttled")
      return
    end

    Rails.cache.write(SyncEgyptianGoldPricesJob::REFRESH_CACHE_KEY, Time.current, expires_in: SyncEgyptianGoldPricesJob::REFRESH_THROTTLE)
    SyncEgyptianGoldPricesJob.perform_later(force: true)
    redirect_back_or_to account_path(@account), notice: t(".queued")
  end

  private
    def set_account
      super
      require_gold_account!
    end

    def set_manageable_account
      super
      require_gold_account!
    end

    def require_gold_account!
      raise ActiveRecord::RecordNotFound unless @account.accountable_type == "GoldAsset"
    end

    def gold_account_create_attributes
      attrs = account_params.except(:return_to, :opening_balance_date, :cost_basis_method, :balance)
      attrs[:currency] = GoldAsset::CURRENCY
      attrs[:owner] = Current.user
      attrs[:logo_chosen] = logo_chosen?
      attrs[:accountable_type] = "GoldAsset"
      attrs
    end

    def apply_computed_balances(account, gold_asset, opening_balance_date)
      current_value = gold_asset.resale_value.presence || gold_asset.total_cost
      account.balance = current_value
      account.cash_balance = current_value
      account.currency = GoldAsset::CURRENCY
      gold_asset.purchase_date = opening_balance_date
    end

    def persist_opening_and_current_balances(account, gold_asset, opening_balance_date)
      current_value = account.balance
      # Cost basis lives on gold_assets columns. A same-day opening anchor is
      # also today's balance, so opening at resale keeps a later market update
      # from rewriting purchase cost.
      opening_value = if opening_balance_date < Date.current
        gold_asset.total_cost
      else
        current_value
      end

      manager = Account::OpeningBalanceManager.new(account)
      result = manager.set_opening_balance(balance: opening_value, date: opening_balance_date)
      raise result.error if result.error

      if opening_balance_date >= Date.current
        opening_entry = account.valuations.opening_anchor.includes(:entry).first&.entry
        opening_entry&.update!(name: Valuation.build_opening_resale_name)
      end

      if opening_value != current_value && manager.opening_date < Date.current
        reconciliation = Account::ReconciliationManager.new(account).reconcile_balance(
          balance: current_value,
          date: Date.current
        )
        raise reconciliation.error_message unless reconciliation.success?
      end

      account.auto_share_with_family! if account.family.share_all_by_default?
      account.sync_later
    end

    def refresh_manual_or_auto_balance(account, gold_asset)
      value = gold_asset.resale_value
      return if value.blank?

      result = account.set_current_balance(value)
      raise ActiveRecord::RecordInvalid.new(account) unless result.success?
    end

    def attach_submitted_files(gold_asset)
      files = submitted_attachments
      return if files.empty?

      GoldAsset::AttachmentUpload.new(gold_asset).call(files)
    end

    def submitted_attachments
      Array.wrap(params.dig(:account, :accountable_attributes, :attachments) || params[:attachments]).compact_blank
    end

    def purchase_date_from_params
      raw = account_params[:opening_balance_date].presence ||
            params.dig(:account, :accountable_attributes, :purchase_date).presence
      raw&.to_date
    rescue Date::Error
      nil
    end

    def account_params
      super.tap do |permitted|
        permitted[:currency] = GoldAsset::CURRENCY
      end
    end
end
