# Projects property cash flow from recorded schedules and raise rules.
# It never writes installments, dues, receipts, or expenses.
class Property::Forecast
  HORIZONS = { "12" => 12, "60" => 60 }.freeze

  attr_reader :property, :as_of, :months, :bucket, :continue_rent

  def initialize(property, as_of: Date.current, months: 12, bucket: "month", continue_rent: false)
    @property = property
    @as_of = as_of
    @months = HORIZONS.fetch(months.to_s, 12)
    @bucket = bucket.to_s == "year" ? "year" : "month"
    @continue_rent = ActiveModel::Type::Boolean.new.cast(continue_rent)
  end

  def periods
    @periods ||= build_periods
  end

  def totals
    {
      rent: periods.sum(BigDecimal("0")) { |period| period[:rent] },
      installments: periods.sum(BigDecimal("0")) { |period| period[:installments] },
      expenses: periods.sum(BigDecimal("0")) { |period| period[:expenses] },
      net: periods.sum(BigDecimal("0")) { |period| period[:net] }
    }
  end

  def arrears
    @arrears ||= begin
      rent = property.rent_contracts.includes(:dues).sum(BigDecimal("0")) do |contract|
        contract.dues.sum(BigDecimal("0")) { |due| contract.counts_due?(due) && due.due_date < as_of && !due.paid? ? due.remaining_amount : 0 }
      end
      installments = property.installments.outstanding.sum(BigDecimal("0")) { |row| row.due_date < as_of ? row.remaining_amount : 0 }
      { rent: rent, installments: installments, total: rent + installments }
    end
  end

  def remaining_installments
    property.remaining_installments_amount
  end

  def payoff_on
    property.installment_payoff_on
  end

  def monthly_expense_estimate
    @monthly_expense_estimate ||= begin
      from = as_of - 1.year
      total = property.expense_total(from: from, to: as_of)
      Property::MoneyRounding.round(total / 12, property.account.currency)
    end
  end

  def assumptions
    [
      I18n.t("properties.forecast.assumptions.recorded_schedules"),
      I18n.t("properties.forecast.assumptions.raises"),
      I18n.t("properties.forecast.assumptions.expenses", amount: monthly_expense_estimate.to_s("F")),
      continue_rent ? I18n.t("properties.forecast.assumptions.rent_continues") : I18n.t("properties.forecast.assumptions.rent_stops"),
      I18n.t("properties.forecast.assumptions.no_records")
    ]
  end

  private
    def build_periods
      horizon_end = horizon_finish
      rent_events = rent_cashflows(horizon_end)
      installment_events = installment_cashflows(horizon_end)
      remaining = remaining_installments
      buckets = bucket_starts

      buckets.map do |start_on|
        finish_on = bucket_end(start_on)
        rent = sum_between(rent_events, start_on, finish_on)
        installments = sum_between(installment_events, start_on, finish_on)
        expenses = expense_for(start_on, finish_on)
        remaining = [ remaining - installments, BigDecimal("0") ].max
        {
          start_on: start_on,
          label: bucket_label(start_on),
          rent: rent,
          installments: installments,
          expenses: expenses,
          net: rent - installments - expenses,
          remaining_installments: remaining
        }
      end
    end

    def horizon_finish
      (as_of.beginning_of_month + (months - 1).months).end_of_month
    end

    def rent_cashflows(horizon_end)
      events = []
      property.rent_contracts.includes(:dues, :rent_raises).find_each do |contract|
        contract.dues.each do |due|
          next unless contract.counts_due?(due)
          next if due.paid?
          next if due.due_date < as_of
          next if due.due_date > horizon_end

          events << { date: due.due_date, amount: due.remaining_amount }
        end
        next unless continue_rent && !contract.manually_ended? && !contract.successor? && contract.effective_end_date < horizon_end
        next if contract.status.in?(%w[draft cancelled])

        months_step = Property::RentSchedule::FREQUENCIES.fetch(contract.payment_frequency)
        cursor = contract.effective_end_date + 1.day
        while cursor <= horizon_end
          events << { date: cursor, amount: contract.pricing.amount_on(cursor, continue_after_end: true) } if cursor >= as_of
          cursor += months_step.months
        end
      end
      events
    end

    def installment_cashflows(horizon_end)
      property.installments.outstanding.filter_map do |installment|
        next if installment.due_date < as_of
        next if installment.due_date > horizon_end

        { date: installment.due_date, amount: installment.remaining_amount }
      end
    end

    def bucket_starts
      month_starts = Array.new(months) { |index| as_of.beginning_of_month + index.months }
      return month_starts if bucket == "month"

      month_starts.map(&:beginning_of_year).uniq
    end

    def bucket_end(start_on)
      finish = bucket == "year" ? start_on.end_of_year : start_on.end_of_month
      [ finish, horizon_finish ].min
    end

    def bucket_label(start_on)
      bucket == "year" ? start_on.year.to_s : I18n.l(start_on, format: :short_month_year)
    end

    def sum_between(events, start_on, finish_on)
      events.sum(BigDecimal("0")) { |event| event[:date].between?(start_on, finish_on) ? event[:amount].to_d : 0 }
    end

    def expense_for(start_on, finish_on)
      months_in_bucket = 0
      cursor = [ start_on, as_of.beginning_of_month ].max.beginning_of_month
      while cursor <= finish_on
        months_in_bucket += 1
        cursor = cursor.next_month
      end
      Property::MoneyRounding.round(monthly_expense_estimate * months_in_bucket, property.account.currency)
    end
end
