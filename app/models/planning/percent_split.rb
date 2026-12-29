# Splits a total by weights so the parts add up exactly in the currency.
# A zero weight always receives zero, and no part is ever negative.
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
    raise ArgumentError, "total must not be negative" if total.negative?

    scale = Property::MoneyRounding.scale_for(currency)
    step = BigDecimal("1") / (10**scale)
    raw = weights.map { |weight| weight.positive? ? total * weight / weight_sum : BigDecimal("0") }
    amounts = raw.map { |amount| floor_to_step(amount, step) }
    leftover_steps = ((total - amounts.sum) / step).round(0).to_i

    order = raw.each_with_index
               .select { |_amount, index| weights[index].positive? }
               .sort_by { |amount, index| [ -(amount - amounts[index]), index ] }
               .map(&:last)

    leftover_steps.times do |offset|
      amounts[order[offset % order.size]] += step
    end

    amounts.map { |amount| Planning::Money.round(amount, currency) }
  end

  def floor_to_step(amount, step)
    ((amount / step).floor) * step
  end
end
