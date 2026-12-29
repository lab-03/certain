# Ranks owned assets by the cost of raising cash. Never borrows, never writes
# ledger rows, and never guesses a missing exchange rate or gold price.
class CashRaiseCalculator
  SOURCE_TYPES = %w[Depository GoldAsset Investment Crypto].freeze
  AMOUNT_FORMAT = /\A\d+(\.\d+)?\z/

  Source = Data.define(
    :account,
    :kind,
    :gross,
    :spread_percent,
    :fixed_fee,
    :settlement_days,
    :excluded,
    :estimated,
    :available_on,
    :too_late,
    :unavailable_reason,
    :max_net,
    :sell_gross,
    :cost,
    :net_proceeds,
    :covers
  )

  Pick = Data.define(:source, :sell_gross, :cost, :net_proceeds)

  attr_reader :user, :family, :as_of, :amount_error, :date_error

  def initialize(user:, amount: nil, needed_by: nil, as_of: Date.current)
    @user = user
    @family = user.family
    @as_of = as_of
    @typed_amount = amount
    @typed_date = needed_by
    @missing_rate_currencies = Set.new
    @missing_gold_prices = []
  end

  def currency
    family.currency
  end

  def needed_amount
    @needed_amount ||= parse_amount
  end

  def needed_by
    @needed_by ||= parse_date
  end

  def sources
    @sources ||= build_sources
  end

  def ranked_sources
    sources.select { |source| source.unavailable_reason.nil? && !source.excluded && !source.too_late }
           .sort_by { |source| [ source.covers ? 0 : 1, source.cost || BigDecimal("Infinity"), source.account.name ] }
  end

  def too_late_sources
    sources.select { |source| source.too_late && source.unavailable_reason.nil? && !source.excluded }
  end

  def unavailable_sources
    sources.select { |source| source.unavailable_reason.present? }
  end

  def excluded_sources
    sources.select(&:excluded)
  end

  def combination
    return [] if needed_amount.nil? || needed_by.nil?

    remaining = needed_amount
    picks = []
    ranked_sources.sort_by { |source| [ cost_rate(source), source.account.name ] }.each do |source|
      break if remaining <= 0

      plan = plan_for(source, remaining)
      next if plan[:net_proceeds] <= 0

      picks << Pick.new(source: source, sell_gross: plan[:sell_gross], cost: plan[:cost], net_proceeds: plan[:net_proceeds])
      remaining -= plan[:net_proceeds]
    end
    picks
  end

  def combination_net
    combination.sum(&:net_proceeds)
  end

  def shortfall
    return if needed_amount.nil?

    [ needed_amount - combination_net, BigDecimal("0") ].max
  end

  def missing_rate_currencies
    sources
    @missing_rate_currencies.to_a.sort
  end

  def missing_gold_prices
    sources
    @missing_gold_prices.uniq
  end

  def save_sources!(rows, accessible_account_ids:)
    accessible = accessible_account_ids.map(&:to_s)
    parsed = parse_source_rows(rows, accessible)
    raise ActiveRecord::RecordInvalid, invalid_record(parsed[:errors]) if parsed[:errors].any?

    CashRaiseSource.transaction do
      parsed[:rows].each do |row|
        record = family.cash_raise_sources.find_or_initialize_by(account_id: row[:account_id])
        record.assign_attributes(row.except(:account_id))
        record.save!
      end
    end
  end

  private
    def finance_accounts
      user.finance_accounts.visible.included_in_reports
    end

    def build_sources
      saved = family.cash_raise_sources.index_by(&:account_id)
      finance_accounts.where(accountable_type: SOURCE_TYPES).includes(:accountable).order(:name).filter_map do |account|
        build_source(account, saved[account.id])
      end
    end

    def build_source(account, saved)
      defaults = CashRaiseSource.defaults_for(account, currency)
      estimated = saved.nil?
      spread = saved&.spread_percent || defaults[:spread_percent]
      fixed = saved&.fixed_fee || defaults[:fixed_fee]
      days = saved&.settlement_days || defaults[:settlement_days]
      excluded = saved&.excluded || false
      available_on = as_of + days.to_i
      too_late = needed_by.present? && available_on > needed_by
      gross, reason = gross_value(account)

      source = Source.new(
        account: account,
        kind: account.accountable_type,
        gross: gross,
        spread_percent: spread.to_d,
        fixed_fee: fixed.to_d,
        settlement_days: days.to_i,
        excluded: excluded,
        estimated: estimated,
        available_on: available_on,
        too_late: too_late,
        unavailable_reason: reason,
        max_net: nil,
        sell_gross: nil,
        cost: nil,
        net_proceeds: nil,
        covers: false
      )
      return source if reason.present? || gross.nil?
      if gross <= 0
        return Source.new(**source.to_h.merge(unavailable_reason: :no_balance, gross: [ gross, BigDecimal("0") ].max))
      end

      plan = needed_amount ? plan_for(source, needed_amount) : empty_plan(source)
      built = Source.new(**source.to_h.merge(plan))
      return built if built.max_net.to_d.positive?

      Source.new(**built.to_h.merge(unavailable_reason: :fees_exceed_value, sell_gross: nil, cost: nil, net_proceeds: nil, covers: false))
    end

    def empty_plan(source)
      max_net = net_from_gross(source.gross, source.spread_percent, source.fixed_fee)
      { max_net: max_net, sell_gross: nil, cost: nil, net_proceeds: nil, covers: false }
    end

    def plan_for(source, needed)
      max_net = net_from_gross(source.gross, source.spread_percent, source.fixed_fee)
      return { max_net: max_net, sell_gross: source.gross, cost: source.gross, net_proceeds: BigDecimal("0"), covers: false } if max_net <= 0

      if max_net >= needed
        sell = gross_for_net(needed, source.spread_percent, source.fixed_fee, source.gross)
        net = [ net_from_gross(sell, source.spread_percent, source.fixed_fee), needed ].min
        { max_net: max_net, sell_gross: sell, cost: sell - net, net_proceeds: net, covers: true }
      else
        { max_net: max_net, sell_gross: source.gross, cost: source.gross - max_net, net_proceeds: max_net, covers: false }
      end
    end

    def net_from_gross(gross, spread, fixed)
      proceeds = gross * (1 - spread.to_d / 100) - fixed.to_d
      [ Planning::Money.round(proceeds, currency), BigDecimal("0") ].max
    end

    def gross_for_net(needed, spread, fixed, available)
      rate = 1 - spread.to_d / 100
      raw = (needed + fixed.to_d) / rate
      gross = ceil_money(raw)
      gross = available if gross > available && net_from_gross(available, spread, fixed) >= needed
      [ gross, available ].min
    end

    def ceil_money(amount)
      scale = Property::MoneyRounding.scale_for(currency)
      step = BigDecimal("1") / (10**scale)
      units = (amount / step).ceil
      Planning::Money.round(units * step, currency)
    end

    def cost_rate(source)
      return BigDecimal("Infinity") if source.max_net.to_d <= 0

      (source.gross - source.max_net) / source.max_net
    end

    def gross_value(account)
      if account.accountable_type == "GoldAsset"
        gold_gross(account)
      else
        converted = convert(account.balance, account.currency)
        return [ nil, :missing_rate ] if converted.nil?

        [ converted, nil ]
      end
    end

    def gold_gross(account)
      value = account.accountable.resale_value
      if value.blank?
        @missing_gold_prices << account.name
        return [ nil, :missing_gold_price ]
      end

      converted = convert(value, GoldAsset::CURRENCY)
      return [ nil, :missing_rate ] if converted.nil?

      [ converted, nil ]
    end

    def convert(amount, from_currency)
      Planning::Money.convert(amount, from_currency, currency, date: as_of, missing: @missing_rate_currencies)
    end

    def parse_amount
      return if @typed_amount.blank?

      raw = @typed_amount.to_s.strip
      unless raw.match?(AMOUNT_FORMAT)
        @amount_error = :not_a_number
        return
      end

      amount = raw.to_d
      if amount <= 0
        @amount_error = :greater_than_zero
        return
      end

      Planning::Money.round(amount, currency)
    end

    def parse_date
      return as_of if @typed_date.blank?

      Date.iso8601(@typed_date.to_s)
    rescue Date::Error
      @date_error = :invalid_date
      nil
    end

    def parse_source_rows(rows, accessible)
      errors = []
      parsed = Array(rows).filter_map do |row|
        attrs = row.to_h.with_indifferent_access
        account_id = attrs[:account_id].to_s
        next if account_id.blank?
        unless accessible.include?(account_id)
          errors << :account_invalid
          next
        end

        spread = parse_number(attrs[:spread_percent], errors, :spread_invalid)
        fixed = parse_number(attrs[:fixed_fee], errors, :fixed_fee_invalid)
        days = parse_days(attrs[:settlement_days], errors)
        next if spread.nil? || fixed.nil? || days.nil?

        {
          account_id: account_id,
          spread_percent: spread,
          fixed_fee: fixed,
          settlement_days: days,
          excluded: ActiveModel::Type::Boolean.new.cast(attrs[:excluded]) || false
        }
      end
      { rows: parsed, errors: errors.uniq }
    end

    def parse_number(raw, errors, error)
      value = raw.to_s.strip
      unless value.match?(CashRaiseSource::NUMBER_FORMAT)
        errors << error
        return
      end

      number = value.to_d
      if error == :spread_invalid && (number.negative? || number >= 100)
        errors << error
        return
      end
      if error == :fixed_fee_invalid && number.negative?
        errors << error
        return
      end

      number
    end

    def parse_days(raw, errors)
      value = raw.to_s.strip
      unless value.match?(/\A\d+\z/)
        errors << :days_invalid
        return
      end

      value.to_i
    end

    def invalid_record(errors)
      record = CashRaiseSource.new(family: family)
      errors.each { |error| record.errors.add(:base, error) }
      record
    end
end
