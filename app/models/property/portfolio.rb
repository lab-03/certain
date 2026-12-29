# Portfolio figures for the properties the current user can access.
# Totals stay grouped by currency so mixed-currency holdings are never added.
class Property::Portfolio
  EXPIRING_WITHIN_DAYS = 60
  UPCOMING_WITHIN_DAYS = 30
  LIST_LIMIT = 8

  attr_reader :user, :as_of

  def initialize(user:, as_of: Date.current)
    @user = user
    @as_of = as_of
  end

  def accounts
    @accounts ||= user.accessible_accounts
                      .where(accountable_type: "Property", status: %w[active draft])
                      .includes(accountable: [ :installments, :rent_contracts ])
                      .order(:name)
                      .to_a
  end

  def properties
    accounts.filter_map(&:property)
  end

  def totals_by_currency
    accounts.group_by(&:currency).transform_values do |group|
      current_value = group.sum(BigDecimal("0")) { |account| account.balance.to_d }
      purchase = group.sum(BigDecimal("0")) { |account| purchase_amount_for(account) }
      remaining = group.sum(BigDecimal("0")) { |account| account.property.remaining_installments_amount }
      {
        count: group.size,
        current_value: current_value,
        purchase_price: purchase,
        remaining_installments: remaining,
        equity: current_value - remaining
      }
    end
  end

  def upcoming_installments
    installments_scope.where(due_date: as_of..(as_of + UPCOMING_WITHIN_DAYS)).order(:due_date)
  end

  def overdue_installments
    installments_scope.where("due_date < ?", as_of).order(:due_date)
  end

  def upcoming_rent
    rent_dues_scope.where(due_date: as_of..(as_of + UPCOMING_WITHIN_DAYS)).order(:due_date)
  end

  def overdue_rent
    rent_dues_scope.where("due_date < ?", as_of).order(:due_date)
  end

  def expiring_contracts
    PropertyRentContract.active
                        .where(property_id: property_ids)
                        .where(end_date: as_of..(as_of + EXPIRING_WITHIN_DAYS))
                        .includes(property: :account)
                        .order(:end_date)
  end

  private
    def property_ids
      @property_ids ||= properties.map(&:id)
    end

    def purchase_amount_for(account)
      stored = account.property[:purchase_price]
      return stored.to_d if stored.present?

      first_valuation_amounts[account.id] || account.balance.to_d
    end

    def first_valuation_amounts
      @first_valuation_amounts ||= begin
        rows = Entry.where(account_id: accounts.map(&:id), entryable_type: "Valuation").order(:account_id, :date).pluck(:account_id, :amount)
        rows.each_with_object({}) { |(account_id, amount), hash| hash[account_id] ||= amount.to_d }
      end
    end

    def installments_scope
      PropertyInstallment.outstanding.where(property_id: property_ids).includes(property: :account)
    end

    def rent_dues_scope
      PropertyRentDue.outstanding
                     .joins(:property_rent_contract)
                     .where(property_rent_contracts: { property_id: property_ids, status: "active" })
                     .includes(property_rent_contract: { property: :account })
    end
end
