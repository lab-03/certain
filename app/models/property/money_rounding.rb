# Rounds a BigDecimal to the currency's minor units so generated schedules
# add up exactly in the account currency.
module Property::MoneyRounding
  module_function

  def scale_for(currency)
    Money::Currency.new(currency).default_precision
  rescue Money::Currency::UnknownCurrencyError, ArgumentError
    2
  end

  def round(amount, currency)
    amount.to_d.round(scale_for(currency))
  end

  # Splits +total+ into +count+ parts that sum exactly to +total+.
  def split_exactly(total, count, currency)
    raise ArgumentError, "count must be positive" unless count.to_i.positive?

    total = round(total, currency)
    count = count.to_i
    base = round(total / count, currency)
    amounts = Array.new(count, base)
    amounts[-1] = round(total - (base * (count - 1)), currency)
    amounts
  end
end
