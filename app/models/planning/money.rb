# Shared rounding and currency conversion for planning tools. Amounts stay
# in the household currency; a missing rate is recorded and left out.
module Planning::Money
  module_function

  def round(amount, currency)
    Property::MoneyRounding.round(amount, currency)
  end

  def convert(amount, from_currency, to_currency, date:, missing:)
    amount = amount.to_d
    return amount if from_currency == to_currency

    Money.new(amount, from_currency).exchange_to(to_currency, date: date).amount
  rescue Money::ConversionError
    missing << from_currency
    nil
  end
end
