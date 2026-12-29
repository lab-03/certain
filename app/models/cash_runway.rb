# Combined household cash forecast. Reads balances, history, recurring
# series and property schedules; never writes ledger transactions, never
# projects interest, and never raises FX alerts.
class CashRunway
  HISTORY_MONTHS = 12
  CASH_ACCOUNT_TYPES = %w[Depository].freeze
  MATCH_WINDOW_DAYS = 7

  Month = Data.define(
    :start_on,
    :label,
    :starting_cash,
    :income,
    :spending,
    :property_rent,
    :property_installments,
    :property_expenses,
    :ending_cash,
    :below_zero,
    :below_buffer
  )

  Removal = Data.define(:kind, :label, :amount, :direction)

  attr_reader :user, :family, :setting, :as_of

  def initialize(user:, setting: nil, as_of: Date.current)
    @user = user
    @family = user.family
    @setting = setting || CashRunwaySetting.for(family)
    @as_of = as_of
  end

  def currency
    family.currency
  end

  def cash_accounts
    @cash_accounts ||= finance_accounts
                         .where(accountable_type: CASH_ACCOUNT_TYPES)
                         .order(:name)
                         .to_a
  end

  def starting_cash
    @starting_cash ||= cash_accounts.sum(BigDecimal("0")) do |account|
      convert(account.balance, account.currency, as_of) || BigDecimal("0")
    end
  end

  def missing_rate_currencies
    months
    missing_rate_currencies_set.to_a.sort
  end

  def historical_income
    history[:income]
  end

  def historical_spending
    history[:spending]
  end

  def recurring_income
    recurring[:income]
  end

  def recurring_spending
    recurring[:spending]
  end

  def derived_income
    combine(historical_income, recurring_income)
  end

  def derived_spending
    combine(historical_spending, recurring_spending)
  end

  def expected_income
    setting.monthly_income_override.nil? ? derived_income : setting.monthly_income_override.to_d
  end

  def expected_spending
    setting.monthly_spending_override.nil? ? derived_spending : setting.monthly_spending_override.to_d
  end

  def months
    @months ||= build_months(include_income: true)
  end

  def months_if_income_stopped
    @months_if_income_stopped ||= build_months(include_income: false)
  end

  def lowest_projected_balance
    months.map(&:ending_cash).min || starting_cash
  end

  def shortfall_months
    months.select { |month| month.below_zero || month.below_buffer }
  end

  def runway_months
    runway_from(months)
  end

  def runway_if_income_stopped
    runway_from(months_if_income_stopped)
  end

  def runway_covers_horizon?(value = runway_if_income_stopped)
    value >= setting.horizon_months && months_if_income_stopped.none?(&:below_zero)
  end

  def excluded_categories
    family.categories.where(id: setting.excluded_category_ids).order(:name)
  end

  def selectable_categories
    family.categories.alphabetically
  end

  def removals
    history
    @removals
  end

  def assumptions
    [
      I18n.t("cash_runways.assumptions.cash_accounts"),
      I18n.t("cash_runways.assumptions.history", months: HISTORY_MONTHS),
      I18n.t("cash_runways.assumptions.recurring"),
      I18n.t("cash_runways.assumptions.overrides"),
      I18n.t("cash_runways.assumptions.current_month"),
      I18n.t("cash_runways.assumptions.property"),
      I18n.t("cash_runways.assumptions.double_count"),
      I18n.t("cash_runways.assumptions.transfers"),
      I18n.t("cash_runways.assumptions.fx"),
      I18n.t("cash_runways.assumptions.no_interest"),
      I18n.t("cash_runways.assumptions.no_records"),
      setting.continue_rent? ? I18n.t("cash_runways.assumptions.rent_continues") : I18n.t("cash_runways.assumptions.rent_stops")
    ]
  end

  private
    def finance_accounts
      user.finance_accounts.visible.included_in_reports
    end

    def history_account_ids
      @history_account_ids ||= finance_accounts.pluck(:id)
    end

    def excluded_category_ids
      @excluded_category_ids ||= begin
        ids = Array(setting.excluded_category_ids).compact
        family.categories.where(id: ids).or(family.categories.where(parent_id: ids)).pluck(:id)
      end
    end

    def property_cost_tag_ids
      @property_cost_tag_ids ||= property_accounts.filter_map { |account| account.property.cost_tag_id }
    end

    def history
      @history ||= begin
        @removals = []
        income_months = Hash.new { |hash, key| hash[key] = BigDecimal("0") }
        spending_months = Hash.new { |hash, key| hash[key] = BigDecimal("0") }
        excluded_ids = excluded_bank_transaction_ids

        history_transactions.each do |transaction|
          entry = transaction.entry
          converted = convert(entry.amount.abs, entry.currency, entry.date)
          next if converted.nil?

          month = entry.date.beginning_of_month
          income = income_transaction?(transaction, entry)

          if (reason = excluded_ids[transaction.id])
            record_removal(reason, entry.name, converted, income ? :income : :spending)
            next
          end

          if income
            income_months[month] += converted
          else
            spending_months[month] += converted
          end
        end

        {
          income: median(income_months.values),
          spending: median(spending_months.values)
        }
      end
    end

    def history_transactions
      return Transaction.none if history_account_ids.empty?

      Transaction.joins(:entry)
                 .merge(Transaction.excluding_pending)
                 .where(entries: { account_id: history_account_ids, excluded: false, date: history_range })
                 .where.not(kind: family.analytics_excluded_kinds)
                 .where(
                   "transactions.investment_activity_label IS NULL OR transactions.investment_activity_label NOT IN (?)",
                   [ "Transfer", "Sweep In", "Sweep Out", "Exchange" ]
                 )
                 .includes(:entry, :tags)
    end

    def history_range
      finish = as_of.beginning_of_month - 1.day
      start = (finish.beginning_of_month - (HISTORY_MONTHS - 1).months)
      start..finish
    end

    def income_transaction?(transaction, entry)
      return false if %w[investment_contribution loan_payment].include?(transaction.kind)

      entry.amount.negative?
    end

    # Only bank rows leave the baseline. Recorded property amounts are never
    # subtracted from totals. Each recorded flow can claim at most one matching
    # bank row, preferring a cost-tagged row, and each bank row is claimed once.
    def excluded_bank_transaction_ids
      excluded = {}
      claimed = Set.new
      transactions = history_transactions.to_a

      recorded_property_flows.each do |flow|
        match = matching_bank_transaction(flow, transactions, claimed)
        next unless match

        claimed << match.id
        excluded[match.id] = cost_tagged?(match) ? :cost_tag : :recorded_property
      end

      transactions.each do |transaction|
        next if excluded.key?(transaction.id)
        next unless cost_tagged?(transaction)

        excluded[transaction.id] = :cost_tag
      end

      transactions.each do |transaction|
        next if excluded.key?(transaction.id)
        next unless transaction.category_id.present? && excluded_category_ids.include?(transaction.category_id)

        excluded[transaction.id] = :category
      end

      excluded
    end

    def matching_bank_transaction(flow, transactions, claimed)
      candidates = transactions.select do |transaction|
        entry = transaction.entry
        !claimed.include?(transaction.id) &&
          flow[:income] == income_transaction?(transaction, entry) &&
          flow[:currency] == entry.currency &&
          flow[:amount] == entry.amount.abs &&
          (flow[:date] - entry.date).abs <= MATCH_WINDOW_DAYS
      end
      candidates.find { |transaction| cost_tagged?(transaction) } || candidates.first
    end

    def cost_tagged?(transaction)
      (transaction.tags.map(&:id) & property_cost_tag_ids).any?
    end

    def recorded_property_flows
      @recorded_property_flows ||= begin
        flows = []
        property_ids = property_accounts.map { |account| account.property.id }

        PropertyRentReceipt.joins(property_rent_due: :property_rent_contract)
                           .where(property_rent_contracts: { property_id: property_ids })
                           .where(received_on: history_range)
                           .includes(property_rent_due: { property_rent_contract: { property: :account } })
                           .find_each do |receipt|
          account = receipt.property.account
          flows << { id: "receipt-#{receipt.id}", date: receipt.received_on, amount: receipt.amount.to_d, currency: account.currency, income: true, label: receipt.property.account.name }
        end

        PropertyInstallmentPayment.joins(:property_installment)
                                  .where(property_installments: { property_id: property_ids })
                                  .where(paid_on: history_range)
                                  .includes(property_installment: { property: :account })
                                  .find_each do |payment|
          account = payment.property.account
          flows << { id: "payment-#{payment.id}", date: payment.paid_on, amount: payment.amount.to_d, currency: account.currency, income: false, label: payment.property.account.name }
        end

        PropertyExpense.where(property_id: property_ids, incurred_on: history_range).includes(property: :account).find_each do |expense|
          account = expense.property.account
          flows << { id: "expense-#{expense.id}", date: expense.incurred_on, amount: expense.amount.to_d, currency: account.currency, income: false, label: expense.property.account.name }
        end

        flows
      end
    end

    def record_removal(kind, label, amount, direction)
      @removals << Removal.new(kind: kind, label: label, amount: amount, direction: direction)
    end

    def recurring
      @recurring ||= begin
        income = BigDecimal("0")
        spending = BigDecimal("0")

        recurring_series.find_each do |series|
          next unless recurring_series_included?(series)

          monthly = series.monthly_equivalent_amount(on: as_of)
          converted = convert(monthly.amount.abs, series.currency, as_of)
          next if converted.nil?

          if series.amount.negative?
            income += converted
          else
            spending += converted
          end
        end

        { income: income, spending: spending }
      end
    end

    def remaining_recurring
      @remaining_recurring ||= begin
        income = BigDecimal("0")
        spending = BigDecimal("0")
        month_end = as_of.end_of_month

        recurring_series.find_each do |series|
          next unless recurring_series_included?(series)

          series.schedule.occurrences_between(as_of, month_end).each do |date|
            converted = convert(series.amount_on(date).to_d.abs, series.currency, as_of)
            next if converted.nil?

            if series.amount.negative?
              income += converted
            else
              spending += converted
            end
          end
        end

        { income: income, spending: spending }
      end
    end

    def recurring_series_included?(series)
      return false if series.transfer?
      return false if series.category_id.present? && excluded_category_ids.include?(series.category_id)

      true
    end

    def recurring_series
      return RecurringTransaction.none if family.recurring_transactions_disabled?

      family.recurring_transactions.active.within_accounts(finance_accounts).where(destination_account_id: nil)
    end

    def property_months
      @property_months ||= begin
        horizon = setting.horizon_months
        forecast_months = horizon > 12 ? 60 : 12
        totals = Array.new(horizon) { { rent: BigDecimal("0"), installments: BigDecimal("0"), expenses: BigDecimal("0") } }

        property_accounts.each do |account|
          forecast = account.property.forecast(
            as_of: as_of,
            months: forecast_months,
            bucket: "month",
            continue_rent: setting.continue_rent
          )
          currency = account.currency
          periods = forecast.periods.first(horizon)
          periods.each_with_index do |period, index|
            rent = convert(period[:rent], currency, as_of)
            installments = convert(period[:installments], currency, as_of)
            expenses = convert(period[:expenses], currency, as_of)
            next if rent.nil? || installments.nil? || expenses.nil?

            totals[index][:rent] += rent
            totals[index][:installments] += installments
            totals[index][:expenses] += expenses
          end

          arrears_rent = convert(forecast.arrears[:rent], currency, as_of)
          arrears_installments = convert(forecast.arrears[:installments], currency, as_of)
          if arrears_rent && arrears_installments
            totals[0][:rent] += arrears_rent
            totals[0][:installments] += arrears_installments
          end
        end

        totals
      end
    end

    def property_accounts
      @property_accounts ||= finance_accounts.where(accountable_type: "Property").includes(:accountable).to_a
    end

    def build_months(include_income:)
      cash = starting_cash
      buffer = setting.safety_buffer.to_d

      Array.new(setting.horizon_months) do |index|
        start_on = as_of.beginning_of_month + index.months
        property = property_months[index]
        income = include_income ? projected_income(index) : BigDecimal("0")
        spending = projected_spending(index)
        starting = cash
        ending = starting + income - spending + property[:rent] - property[:installments] - property[:expenses]
        cash = ending

        Month.new(
          start_on: start_on,
          label: I18n.l(start_on, format: :short_month_year),
          starting_cash: starting,
          income: income,
          spending: spending,
          property_rent: property[:rent],
          property_installments: property[:installments],
          property_expenses: property[:expenses],
          ending_cash: ending,
          below_zero: ending.negative?,
          below_buffer: ending < buffer
        )
      end
    end

    def projected_income(index)
      return expected_income unless index.zero?

      if setting.monthly_income_override
        round_money(expected_income * current_month_remaining_ratio)
      else
        remaining_recurring[:income] + round_money([ derived_income - recurring_income, BigDecimal("0") ].max * current_month_remaining_ratio)
      end
    end

    def projected_spending(index)
      return expected_spending unless index.zero?

      if setting.monthly_spending_override
        round_money(expected_spending * current_month_remaining_ratio)
      else
        remaining_recurring[:spending] + round_money([ derived_spending - recurring_spending, BigDecimal("0") ].max * current_month_remaining_ratio)
      end
    end

    def round_money(amount)
      amount.round(Money::Currency.new(currency).default_precision)
    end

    def current_month_remaining_ratio
      days = as_of.end_of_month.day
      remaining = days - as_of.day + 1
      remaining.to_d / days
    end

    def runway_from(projected)
      covered = 0
      projected.each do |month|
        break if month.ending_cash.negative?

        covered += 1
      end
      covered
    end

    def combine(historical, recurring_amount)
      remainder = [ historical - recurring_amount, BigDecimal("0") ].max
      recurring_amount + remainder
    end

    def convert(amount, from_currency, date)
      amount = amount.to_d
      return amount if from_currency == currency

      Money.new(amount, from_currency).exchange_to(currency, date: date).amount
    rescue Money::ConversionError
      missing_rate_currencies_set << from_currency
      nil
    end

    def missing_rate_currencies_set
      @missing_rate_currencies ||= Set.new
    end

    def median(values)
      numbers = values.map(&:to_d).sort
      return BigDecimal("0") if numbers.empty?

      mid = numbers.length / 2
      numbers.length.odd? ? numbers[mid] : (numbers[mid - 1] + numbers[mid]) / 2
    end
end
