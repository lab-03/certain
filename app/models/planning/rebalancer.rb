# Directs a new contribution toward underweight buckets. Nothing is sold.
class Planning::Rebalancer
  Row = Data.define(:key, :name, :current, :target_percent, :amount)

  def initialize(buckets:, contribution:, currency:)
    @buckets = buckets
    @contribution = Planning::Money.round(contribution, currency)
    @currency = currency
  end

  def rows
    @rows ||= build_rows
  end

  def amounts
    rows.map(&:amount)
  end

  private
    def build_rows
      return [] if @buckets.empty? || @contribution.negative?

      currents = @buckets.map { |bucket| bucket[:current].to_d }
      percents = @buckets.map { |bucket| bucket[:target_percent].to_d }
      total_after = currents.sum + @contribution
      targets = percents.map { |percent| total_after * percent / 100 }
      shortfalls = targets.each_with_index.map { |target, index| [ target - currents[index], BigDecimal("0") ].max }

      amounts = if @contribution.zero?
        Array.new(@buckets.size, BigDecimal("0"))
      elsif shortfalls.sum <= 0
        Planning::PercentSplit.call(@contribution, percents, @currency)
      elsif shortfalls.sum <= @contribution
        filled = shortfalls.map { |amount| Planning::Money.round(amount, @currency) }
        leftover = @contribution - filled.sum
        extra = leftover.positive? ? Planning::PercentSplit.call(leftover, percents, @currency) : Array.new(@buckets.size, BigDecimal("0"))
        filled.each_with_index.map { |amount, index| amount + extra[index] }
      else
        Planning::PercentSplit.allocate(@contribution, shortfalls, @currency)
      end

      amounts[-1] = Planning::Money.round(@contribution - amounts[0...-1].sum, @currency) if amounts.any?

      @buckets.each_with_index.map do |bucket, index|
        Row.new(
          key: bucket[:key],
          name: bucket[:name],
          current: currents[index],
          target_percent: percents[index],
          amount: amounts[index]
        )
      end
    end
end
