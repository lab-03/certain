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
                      .includes(accountable: [ :installments, { rent_contracts: [ :rent_raises, { dues: :receipts } ] }, :expenses ])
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
    installments_scope.where("due_date + grace_period_days < ?", as_of).order(:due_date)
  end

  def upcoming_rent
    rent_dues_scope.where(due_date: as_of..(as_of + UPCOMING_WITHIN_DAYS)).order(:due_date)
  end

  def overdue_rent
    rent_dues_scope.where("due_date < ?", as_of).order(:due_date)
  end

  def timeline(days:)
    horizon = as_of + days.to_i
    items = installments_scope.where(due_date: as_of..horizon).map do |installment|
      timeline_item(installment.property.account, installment.due_date, installment.remaining_amount, installment.amount, :installment, installment)
    end
    items.concat(rent_dues_scope.where(due_date: as_of..horizon).map do |due|
      timeline_item(due.property.account, due.due_date, due.remaining_amount, due.amount, :rent, due)
    end)
    items.sort_by { |item| [ item[:due_date], item[:account].name ] }
  end

  def timeline_totals(days:)
    timeline(days: days).group_by { |item| item[:currency] }.transform_values do |rows|
      installments = rows.select { |row| row[:kind] == :installment }
      rent = rows.select { |row| row[:kind] == :rent }
      {
        installments_to_pay: installments.sum(BigDecimal("0")) { |row| row[:amount] },
        rent_expected: rent.sum(BigDecimal("0")) { |row| row[:expected] }
      }
    end
  end

  def analytics_by_currency
    accounts.group_by(&:currency).transform_values do |group|
      reports = group.map { |account| account.property.analytics(as_of: as_of) }
      due = reports.sum(BigDecimal("0"), &:rent_due_to_date)
      collected = reports.sum(BigDecimal("0"), &:rent_collected)
      {
        rent_due: due,
        rent_collected: collected,
        collection_rate: due.zero? ? nil : ((collected / due) * 100).round(1),
        expenses: group.sum(BigDecimal("0")) { |account| account.property.expense_total }
      }
    end
  end

  def forecast_by_currency(months:, bucket:, continue_rent:)
    accounts.group_by(&:currency).transform_values do |group|
      forecasts = group.map { |account| account.property.forecast(as_of: as_of, months: months, bucket: bucket, continue_rent: continue_rent) }
      labels = forecasts.first&.periods&.map { |period| period[:label] } || []
      periods = labels.each_with_index.map do |label, index|
        rent = forecasts.sum(BigDecimal("0")) { |forecast| forecast.periods[index][:rent] }
        installments = forecasts.sum(BigDecimal("0")) { |forecast| forecast.periods[index][:installments] }
        expenses = forecasts.sum(BigDecimal("0")) { |forecast| forecast.periods[index][:expenses] }
        { label: label, rent: rent, installments: installments, expenses: expenses, net: rent - installments - expenses }
      end
      {
        periods: periods,
        assumptions: forecasts.first&.assumptions || [],
        totals: {
          rent: periods.sum(BigDecimal("0")) { |period| period[:rent] },
          installments: periods.sum(BigDecimal("0")) { |period| period[:installments] },
          expenses: periods.sum(BigDecimal("0")) { |period| period[:expenses] },
          net: periods.sum(BigDecimal("0")) { |period| period[:net] }
        },
        arrears: forecasts.sum(BigDecimal("0")) { |forecast| forecast.arrears[:total] }
      }
    end
  end

  def expiring_contracts
    PropertyRentContract.where(property_id: property_ids)
                        .where.not(status: %w[draft cancelled])
                        .where("COALESCE(termination_date, end_date) BETWEEN ? AND ?", as_of, as_of + EXPIRING_WITHIN_DAYS)
                        .where("start_date <= ?", as_of)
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

    def timeline_item(account, due_date, amount, expected, kind, record)
      { account: account, due_date: due_date, amount: amount.to_d, expected: expected.to_d, currency: account.currency, kind: kind, record: record }
    end

    def installments_scope
      PropertyInstallment.outstanding.where(property_id: property_ids).includes(property: :account)
    end

    def rent_dues_scope
      PropertyRentDue.outstanding
                     .joins(:property_rent_contract)
                     .where(property_rent_contracts: { property_id: property_ids, status: %w[active ended] })
                     .where("property_rent_dues.received_amount > 0 OR property_rent_contracts.termination_date IS NULL OR property_rent_dues.due_date <= property_rent_contracts.termination_date")
                     .includes(property_rent_contract: { property: :account })
    end
end
