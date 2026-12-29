module PropertyAccountScoped
  extend ActiveSupport::Concern

  private
    def set_property_account
      account_id = params[:property_id] || params[:id]
      @account = Current.user.accessible_accounts.find(account_id)
      raise ActiveRecord::RecordNotFound unless @account.accountable_type == "Property"

      @property = @account.property
    end

    def require_property_write!
      require_account_permission!(@account)
    end

    def redirect_to_property_tab(tab, notice: nil, alert: nil)
      redirect_to account_path(@account, tab: tab), notice: notice, alert: alert
    end
end
