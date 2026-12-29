# Read-only period returns in household currency, USD, start-of-period
# purchasing power, and grams of 24k gold. Each value and cash flow uses the
# stored rate, gold price, or inflation figure on its own date. Missing
# history is reported for that view instead of filled in.
class ReturnsAfterInflation
  VIEWS = %i[household usd real gold].freeze
  GOLD_KARAT = "24k"
  GOLD_CURRENCY = GoldPriceSnapshot::CURRENCY

  View = Data.define(:key, :available, :reason, :start_value, :end_value, :change, :flows, :investment_return)
  Row = Data.define(
    :account, :name, :kind, :missing_history, :views, :start_on, :end_on,
    :capital_paid, :rent_received, :expenses, :measure
  )

  attr_reader :user, :family, :as_of, :start_on, :end_on, :period_error

  def initialize(user:, start_on: nil, end_on: nil, as_of: Date.current)
    @user = user
    @family = user.family
    @as_of = as_of
    @start_on, @end_on, @period_error = parse_period(start_on, end_on)
    @missing_rates = Set.new
    @missing_gold_dates = Set.new
    @rate_cache = {}
    @gold_cache = {}
  end

  def currency
    family.currency.presence || "USD"
  end

  def setting
    @setting ||= InflationSetting.for(family)
  end

  def observations
    @observations ||= family.inflation_observations.where(currency: currency).chronological.to_a
  end

  def inflation_source
    return :index if index_covers_period?
    return :annual_rate if setting.annual_rate.present?

    :missing
  end

  def household_views
    @household_views ||= VIEWS.index_with { |key| household_view(key) }
  end

  def rows
    @rows ||= accounts.map { |account| row_for(account) }
  end

  # Liabilities stay in net worth. Paying down principal is not an investment
  # return, so they are left out of the per-account list.
  def return_rows
    rows.reject { |row| row.account.liability? }
  end

  def missing_rate_currencies
    household_views
    @missing_rates.to_a.sort
  end

  def missing_gold?
    household_views
    @missing_gold_dates.any?
  end

  def missing_history_names
    rows.select(&:missing_history).map(&:name)
  end

  def save_annual_rate!(raw)
    value = raw.to_s.strip
    setting.annual_rate = value.blank? ? nil : BigDecimal(value)
    setting.save!
  rescue ArgumentError
    setting.errors.add(:annual_rate, :not_a_number)
    raise ActiveRecord::RecordInvalid, setting
  end

  def add_observation!(attrs)
    observation = family.inflation_observations.new(
      currency: currency,
      observed_on: attrs[:observed_on],
      index_value: attrs[:index_value],
      source_note: attrs[:source_note].to_s.strip.presence
    )
    observation.save!
    observation
  end

  def destroy_observation!(id)
    family.inflation_observations.find(id).destroy!
  end

  private
    def parse_period(start_raw, end_raw)
      finish = parse_date(end_raw) || as_of
      start = parse_date(start_raw) || (finish - 1.year)
      return [ start, finish, :invalid ] if start_raw.present? && parse_date(start_raw).nil?
      return [ start, finish, :invalid ] if end_raw.present? && parse_date(end_raw).nil?
      return [ start, finish, :order ] unless start < finish
      return [ start, finish, :future ] if finish > as_of

      [ start, finish, nil ]
    end

    def parse_date(value)
      return value if value.is_a?(Date)
      return if value.blank?

      Date.iso8601(value.to_s)
    rescue ArgumentError
      nil
    end

    def accounts
      @accounts ||= user.finance_accounts.visible.included_in_reports.includes(:accountable).order(:name).to_a
    end

    def account_ids
      @account_ids ||= accounts.map(&:id)
    end

    def household_view(key)
      return unavailable_view(key, :period) if period_error
      return unavailable_view(key, inflation_reason) if key == :real && inflation_source == :missing

      start_total = BigDecimal("0")
      end_total = BigDecimal("0")
      flow_total = BigDecimal("0")
      incomplete = false

      rows.each do |row|
        view = row.views[key]
        unless view.available
          incomplete = true
          next
        end

        start_total += view.start_value
        end_total += view.end_value
        flow_total += view.flows
      end

      if incomplete && rows.any?
        return unavailable_view(key, view_reason(key))
      end

      View.new(
        key: key,
        available: true,
        reason: nil,
        start_value: start_total,
        end_value: end_total,
        change: end_total - start_total,
        flows: flow_total,
        investment_return: end_total - start_total - flow_total
      )
    end

    def view_reason(key)
      case key
      when :usd then :missing_rate
      when :gold then @missing_gold_dates.any? ? :missing_gold : :missing_rate
      when :real then inflation_source == :missing ? inflation_reason : :missing_history
      else :missing_history
      end
    end

    def inflation_reason
      observations.any? ? :inflation_gap : :missing_inflation
    end

    def unavailable_view(key, reason)
      View.new(key: key, available: false, reason: reason, start_value: nil, end_value: nil, change: nil, flows: nil, investment_return: nil)
    end

    def row_for(account)
      property = account.accountable if account.accountable_type == "Property"
      start_native = native_value(account, start_on, property)
      end_native = native_value(account, end_on, property)
      missing = start_native.nil? || end_native.nil?
      flows = missing ? [] : flows_for(account, property)
      capital, rent, expenses = property_components(property)

      Row.new(
        account: account,
        name: account.name,
        kind: account.accountable_type,
        missing_history: missing,
        views: VIEWS.index_with { |key| row_view(key, account, start_native, end_native, flows, missing) },
        start_on: start_on,
        end_on: end_on,
        capital_paid: capital,
        rent_received: rent,
        expenses: expenses,
        measure: measure_for(account, property)
      )
    end

    def row_view(key, account, start_native, end_native, flows, missing)
      return unavailable_view(key, :period) if period_error
      return unavailable_view(key, :missing_history) if missing
      return unavailable_view(key, inflation_reason) if key == :real && inflation_source == :missing

      start_value = convert_view(start_native, account.currency, start_on, key)
      end_value = convert_view(end_native, account.currency, end_on, key)
      converted_flows = flows.map { |amount, date, flow_currency| convert_view(amount, flow_currency, date, key) }
      return unavailable_view(key, view_reason(key)) if start_value.nil? || end_value.nil? || converted_flows.any?(&:nil?)

      signed_start = signed(account, start_value)
      signed_end = signed(account, end_value)
      flow_total = converted_flows.sum(BigDecimal("0"))
      View.new(
        key: key,
        available: true,
        reason: nil,
        start_value: signed_start,
        end_value: signed_end,
        change: signed_end - signed_start,
        flows: flow_total,
        investment_return: signed_end - signed_start - flow_total
      )
    end

    def signed(account, amount)
      account.liability? ? -amount : amount
    end

    def native_value(account, date, property)
      balance = balance_on(account, date)
      return if balance.nil? && existed_on?(account, date)
      return BigDecimal("0") if balance.nil?

      value = balance.end_balance.to_d
      return value unless property

      value - remaining_installments(property, date)
    end

    def existed_on?(account, date)
      first = first_balance_dates[account.id]
      return true if first && first <= date

      account.created_at.to_date <= date && first.nil?
    end

    def balance_on(account, date)
      balances_by_account_and_bound[[ account.id, date ]]
    end

    def balances_by_account_and_bound
      @balances_by_account_and_bound ||= begin
        lookup = {}
        [ start_on, end_on ].each do |date|
          latest_balances(date).each { |balance| lookup[[ balance.account_id, date ]] = balance }
        end
        lookup
      end
    end

    def latest_balances(date)
      return [] if account_ids.empty?

      Balance.find_by_sql([ <<~SQL.squish, account_ids, date ])
        SELECT DISTINCT ON (account_id) *
        FROM balances
        WHERE account_id IN (?) AND date <= ?
        ORDER BY account_id, date DESC
      SQL
    end

    def first_balance_dates
      @first_balance_dates ||= if account_ids.empty?
        {}
      else
        Balance.where(account_id: account_ids).group(:account_id).minimum(:date)
      end
    end

    def measure_for(account, property)
      return :property_equity if property
      return :cash_balance if account.accountable_type == "Depository"
      return :investment_balance if investment_account?(account)

      :account_balance
    end

    def investment_account?(account)
      account.accountable_type.in?(%w[Investment Crypto])
    end

    def flows_for(account, property)
      if property
        property_flows(property)
      elsif investment_account?(account)
        investment_flows(account)
      else
        cash_flows(account)
      end
    end

    # Salary, spending, and debt payments move cash. They are flows, so they
    # do not appear as a cash-account return.
    def cash_flows(account)
      entries_by_account.fetch(account.id, []).select { |entry| entry.entryable_type == "Transaction" }.map do |entry|
        [ -entry.amount.to_d, entry.date, entry.currency ]
      end
    end

    # Dividends, interest, fees, and buys stay inside the investment return.
    # Only contributions and withdrawals classified as external are flows.
    def investment_flows(account)
      classifier = investment_classifiers[account.id]
      entries_by_account.fetch(account.id, []).filter_map do |entry|
        flow_class = classifier.classify(entry)
        next unless flow_class.in?(%i[external_inflow external_outflow])

        [ -entry.amount.to_d, entry.date, entry.currency ]
      end
    end

    def investment_classifiers
      @investment_classifiers ||= accounts.select { |account| investment_account?(account) }.to_h do |account|
        [ account.id, Portfolio::FlowClassifier.new(scope_account_ids: [ account.id ]) ]
      end
    end

    def entries_by_account
      @entries_by_account ||= begin
        return {} if account_ids.empty?

        Entry.where(account_id: account_ids, entryable_type: %w[Transaction Trade])
             .where(date: (start_on + 1)..end_on)
             .where(excluded: false)
             .excluding_pending
             .excluding_split_parents
             .includes(:entryable)
             .order(:date, :id)
             .group_by(&:account_id)
      end
    end

    def property_flows(property)
      flows = []
      payments_in_period(property).each do |payment|
        flows << [ payment.amount.to_d, payment.paid_on, property.account.currency ]
      end
      if payments_in_period(property).empty? && purchase_in_period?(property)
        flows << [ property.buying_price_amount, property.buying_date, property.account.currency ]
      end
      rent_in_period(property).each do |receipt|
        flows << [ -receipt.amount.to_d, receipt.received_on, property.account.currency ]
      end
      expenses_in_period(property).each do |expense|
        flows << [ expense.amount.to_d, expense.incurred_on, property.account.currency ]
      end
      flows
    end

    def property_components(property)
      return [ nil, nil, nil ] unless property

      capital = payments_in_period(property).sum(BigDecimal("0"), &:amount)
      capital = property.buying_price_amount if capital.zero? && purchase_in_period?(property)
      rent = rent_in_period(property).sum(BigDecimal("0"), &:amount)
      expenses = expenses_in_period(property).sum(BigDecimal("0"), &:amount)
      [ capital, rent, expenses ]
    end

    def purchase_in_period?(property)
      date = property.buying_date
      date.present? && date > start_on && date <= end_on && property.buying_price_amount.positive?
    end

    def payments_in_period(property)
      property_payments.fetch(property.id, []).select { |payment| payment.paid_on > start_on && payment.paid_on <= end_on }
    end

    def rent_in_period(property)
      property_receipts.fetch(property.id, []).select { |receipt| receipt.received_on > start_on && receipt.received_on <= end_on }
    end

    def expenses_in_period(property)
      property_expenses.fetch(property.id, []).select { |expense| expense.incurred_on > start_on && expense.incurred_on <= end_on }
    end

    def property_ids
      @property_ids ||= accounts.select { |account| account.accountable_type == "Property" }.map(&:accountable_id)
    end

    def property_payments
      @property_payments ||= load_property_payments
    end

    def load_property_payments
      return {} if property_ids.empty?

      PropertyInstallmentPayment.joins(:property_installment)
        .where(property_installments: { property_id: property_ids })
        .where("property_installment_payments.paid_on <= ?", end_on)
        .includes(:property_installment)
        .group_by { |payment| payment.property_installment.property_id }
    end

    def property_receipts
      @property_receipts ||= if property_ids.empty?
        {}
      else
        PropertyRentReceipt.joins(property_rent_due: :property_rent_contract)
          .where(property_rent_contracts: { property_id: property_ids })
          .where(received_on: (start_on + 1)..end_on)
          .includes(property_rent_due: :property_rent_contract)
          .group_by { |receipt| receipt.property_rent_due.property_rent_contract.property_id }
      end
    end

    def property_expenses
      @property_expenses ||= if property_ids.empty?
        {}
      else
        PropertyExpense.where(property_id: property_ids, incurred_on: (start_on + 1)..end_on).group_by(&:property_id)
      end
    end

    def remaining_installments(property, date)
      scheduled = installment_totals[property.id] || BigDecimal("0")
      paid = property_payments.fetch(property.id, []).select { |payment| payment.paid_on <= date }.sum(BigDecimal("0"), &:amount)
      [ scheduled - paid, BigDecimal("0") ].max
    end

    def installment_totals
      @installment_totals ||= if property_ids.empty?
        {}
      else
        PropertyInstallment.where(property_id: property_ids).group(:property_id).sum(:amount).transform_values(&:to_d)
      end
    end

    def convert_view(amount, from_currency, date, key)
      case key
      when :household
        convert_currency(amount, from_currency, currency, date)
      when :usd
        convert_currency(amount, from_currency, "USD", date)
      when :real
        household = convert_currency(amount, from_currency, currency, date)
        return if household.nil?

        deflate(household, date)
      when :gold
        egp = convert_currency(amount, from_currency, GOLD_CURRENCY, date)
        price = gold_price_on(date)
        return if egp.nil? || price.nil?

        egp / price
      end
    end

    def convert_currency(amount, from_currency, to_currency, date)
      amount = amount.to_d
      return amount if from_currency == to_currency

      rate = stored_rate(from_currency, to_currency, date)
      if rate.nil?
        @missing_rates << from_currency
        @missing_rates << to_currency unless to_currency == currency
        return
      end

      amount * rate
    end

    def stored_rate(from_currency, to_currency, date)
      cache_key = [ from_currency, to_currency, date ]
      return @rate_cache[cache_key] if @rate_cache.key?(cache_key)

      @rate_cache[cache_key] = lookup_rate(from_currency, to_currency, date)
    end

    def lookup_rate(from_currency, to_currency, date)
      direct = rate_on_or_before(from_currency, to_currency, date)
      return direct if direct

      inverse = rate_on_or_before(to_currency, from_currency, date)
      return (BigDecimal("1") / inverse) if inverse

      return if from_currency == "USD" || to_currency == "USD"

      to_usd = lookup_rate(from_currency, "USD", date)
      from_usd = lookup_rate("USD", to_currency, date)
      return if to_usd.nil? || from_usd.nil?

      to_usd * from_usd
    end

    def rate_on_or_before(from_currency, to_currency, date)
      rates_by_pair.fetch([ from_currency, to_currency ], []).reverse_each do |rate_date, rate|
        return rate if rate_date <= date
      end
      nil
    end

    def rates_by_pair
      @rates_by_pair ||= begin
        currencies = (accounts.map(&:currency) + [ currency, "USD", GOLD_CURRENCY ]).uniq
        ExchangeRate.where("rate > 0")
                    .where(from_currency: currencies, to_currency: currencies)
                    .where("date <= ?", end_on)
                    .order(:from_currency, :to_currency, :date)
                    .pluck(:from_currency, :to_currency, :date, :rate)
                    .group_by { |from, to, _, _| [ from, to ] }
                    .transform_values { |rows| rows.map { |_, _, date, rate| [ date, rate.to_d ] } }
      end
    end

    def gold_price_on(date)
      return @gold_cache[date] if @gold_cache.key?(date)

      price = gold_prices.reverse_each.find { |snapshot_date, _| snapshot_date <= date }&.last
      @missing_gold_dates << date if price.nil?
      @gold_cache[date] = price
    end

    def gold_prices
      @gold_prices ||= GoldPriceSnapshot.for_karat(GOLD_KARAT)
                                        .where("fetched_at <= ?", end_on.end_of_day)
                                        .order(:fetched_at)
                                        .pluck(:fetched_at, :dealer_buy_price)
                                        .map { |fetched_at, price| [ fetched_at.to_date, price.to_d ] }
    end

    def index_covers_period?
      index_on(start_on).present? && index_on(end_on).present?
    end

    def index_on(date)
      observations.reverse_each.find { |observation| observation.observed_on <= date }&.index_value&.to_d
    end

    def deflate(amount, date)
      if inflation_source == :index
        start_index = index_on(start_on)
        date_index = index_on(date)
        return if start_index.nil? || date_index.nil? || date_index.zero?

        amount * start_index / date_index
      elsif inflation_source == :annual_rate
        years = (date - start_on).to_d / BigDecimal("365.25")
        factor = (BigDecimal("1") + setting.annual_rate.to_d / 100)**years
        return if factor.zero?

        amount / factor
      end
    end
end
