# Splits a total by weights so the parts add up exactly in the currency.
module Planning::PercentSplit
  module_function

  def call(total, percents, currency)
    weights = percents.map(&:to_d)
    allocate(total, weights, currency)
  end

  def allocate(total, weights, currency)
    total = Planning::Money.round(total, currency)
    weights = weights.map(&:to_d)
    return Array.new(weights.size, BigDecimal("0")) if weights.empty?

    weight_sum = weights.sum
    raise ArgumentError, "weights must be positive" unless weight_sum.positive?

    scale = Property::MoneyRounding.scale_for(currency)
    step = BigDecimal("1") / (10**scale)
    raw = weights.map { |weight| total * weight / weight_sum }
    rounded = raw.map { |amount| Planning::Money.round(amount, currency) }
    remainder = total - rounded.sum

    order = raw.each_with_index.sort_by { |amount, index| [ -(amount - rounded[index]), index ] }.map(&:last)
    index = 0
    while remainder.abs >= step && index < order.size * 20
      slot = order[index % order.size]
      if remainder.positive?
        rounded[slot] += step
        remainder -= step
      else
        rounded[slot] -= step
        remainder += step
      end
      index += 1
    end

    rounded[-1] = Planning::Money.round(rounded[-1] + remainder, currency) unless remainder.zero?
    rounded
  end
end
