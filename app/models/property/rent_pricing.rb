# Rent on a date from the contract's starting rent, its recurring raise,
# and any one-off raises. Existing annual_increase_percent stays the yearly
# percent raise when no separate raise value is stored.
class Property::RentPricing
  KINDS = %w[percent fixed].freeze

  def initialize(contract)
    @contract = contract
  end

  def amount_on(date, continue_after_end: false)
    currency = @contract.property.account.currency
    effective = date
    effective = @contract.end_date if !continue_after_end && @contract.end_date.present? && date > @contract.end_date
    amount = @contract.rent_amount.to_d
    events_through(effective, continue_after_end: continue_after_end).each do |event|
      amount = apply(amount, event[:kind], event[:value])
    end
    Property::MoneyRounding.round(amount, currency)
  end

  def next_raise(as_of: Date.current, continue_after_end: false)
    horizon = continue_after_end ? as_of + 30.years : @contract.end_date
    events_through(horizon, continue_after_end: continue_after_end).find { |event| event[:effective_on] > as_of }
  end

  def history(as_of: Date.current)
    horizon = [ as_of, @contract.end_date ].compact.max
    events_through(horizon, continue_after_end: false).map do |event|
      previous = amount_before(event)
      event.merge(previous_rent: previous, resulting_rent: apply(previous, event[:kind], event[:value]))
    end
  end

  def preview_one_off(effective_on:, kind:, value:)
    date = effective_on.is_a?(Date) ? effective_on : Date.iso8601(effective_on.to_s)
    previous = amount_on(date - 1.day)
    { previous_rent: previous, resulting_rent: Property::MoneyRounding.round(apply(previous, kind, value), @contract.property.account.currency) }
  end

  private
    def events_through(date, continue_after_end:)
      return [] if date.blank? || @contract.start_date.blank?

      (recurring_events(date, continue_after_end: continue_after_end) + one_off_events(date)).sort_by { |event| [ event[:effective_on], event[:source] == "one_off" ? 1 : 0 ] }
    end

    def recurring_events(date, continue_after_end:)
      value = recurring_value
      return [] unless value.positive?

      interval = @contract.raise_interval_months.to_i
      interval = 12 if interval <= 0
      limit = continue_after_end ? date : [ date, @contract.end_date ].compact.min
      events = []
      step = 1
      loop do
        effective_on = @contract.start_date + (step * interval).months
        break if effective_on > limit
        break if step > 360

        events << { effective_on: effective_on, kind: recurring_kind, value: value, source: "recurring" }
        step += 1
      end
      events
    end

    def one_off_events(date)
      raises = @contract.rent_raises
      rows = raises.loaded? ? raises.select { |row| row.source == "one_off" && row.effective_on <= date } : raises.where(source: "one_off").where(effective_on: ..date)
      rows.map { |row| { effective_on: row.effective_on, kind: row.kind, value: row.value.to_d, source: "one_off", notes: row.notes } }
    end

    def amount_before(event)
      amount = @contract.rent_amount.to_d
      events_through(event[:effective_on], continue_after_end: true).each do |prior|
        break if prior.equal?(event) || (prior[:effective_on] == event[:effective_on] && prior[:source] == event[:source] && prior[:kind] == event[:kind] && prior[:value] == event[:value])

        amount = apply(amount, prior[:kind], prior[:value])
      end
      amount
    end

    def recurring_kind
      @contract.raise_kind.presence_in(KINDS) || "percent"
    end

    def recurring_value
      stored = @contract.raise_value
      return stored.to_d if stored.present?
      return @contract.annual_increase_percent.to_d if recurring_kind == "percent"

      BigDecimal("0")
    end

    def apply(amount, kind, value)
      if kind.to_s == "fixed"
        amount + value.to_d
      else
        amount * (1 + (value.to_d / 100))
      end
    end
end
