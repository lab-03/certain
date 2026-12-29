# Combined household cash forecast. Reads balances, history, recurring
# series and property schedules; never writes ledger transactions, never
# projects interest, and never raises FX alerts.
class CashRunway
  HISTORY_MONTHS = 12
  CASH_ACCOUNT_TYPES = %w[Depository].freeze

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
    @cash_accounts ||= accessible_accounts
                         .visible
                         .included_in_reports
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

  def assumptions
    [
      I18n.t("cash_runways.assumptions.cash_accounts"),
      I18n.t("cash_runways.assumptions.history", months: HISTORY_MONTHS),
      I18n.t("cash_runways.assumptions.recurring"),
      I18n.t("cash_runways.assumptions.overrides"),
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
    def accessible_accounts
      user.accessible_accounts
    end

    def history_account_ids
      @history_account_ids ||= accessible_accounts.visible.included_in_reports.pluck(:id)
    end

    def excluded_category_ids
      @excluded_category_ids ||= begin
        ids = Array(setting.excluded_category_ids).compact
        family.categories.where(id: ids).or(family.categories.where(parent_id: ids)).pluck(:id)
      end
    end

    def history
      @history ||= begin
        income_months = Hash.new { |hash, key| hash[key] = BigDecimal("0") }
        spending_months = Hash.new { |hash, key| hash[key] = BigDecimal("0") }

        history_transactions.each do |transaction|
          entry = transaction.entry
          converted = convert(entry.amount.abs, entry.currency, entry.date)
          next if converted.nil?

          month = entry.date.beginning_of_month
          if income_transaction?(transaction, entry)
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
                 .includes(:entry)
                 .then do |scope|
                   if excluded_category_ids.any?
                     scope.where("transactions.category_id IS NULL OR transactions.category_id NOT IN (?)", excluded_category_ids)
                   else
                     scope
                   end
                 end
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

    def recurring
      @recurring ||= begin
        income = BigDecimal("0")
        spending = BigDecimal("0")

        recurring_series.find_each do |series|
          next if series.transfer?
          next if series.category_id.present? && excluded_category_ids.include?(series.category_id)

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

    def recurring_series
      return RecurringTransaction.none if family.recurring_transactions_disabled?

      family.recurring_transactions.active.accessible_by(user).where(destination_account_id: nil)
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
      accessible_accounts.visible.where(accountable_type: "Property").includes(:accountable).to_a
    end

    def build_months(include_income:)
      cash = starting_cash
      income = include_income ? expected_income : BigDecimal("0")
      spending = expected_spending
      buffer = setting.safety_buffer.to_d

      Array.new(setting.horizon_months) do |index|
        start_on = as_of.beginning_of_month + index.months
        property = property_months[index]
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
