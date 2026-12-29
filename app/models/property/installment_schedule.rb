# Builds an interest-free purchase schedule: an optional down payment, then
# equal installments whose rounded amounts add up to the remaining balance.
# Regenerating keeps every generated row that already has a payment.
class Property::InstallmentSchedule
  FREQUENCIES = {
    "monthly" => 1,
    "quarterly" => 3,
    "semi_annual" => 6,
    "annual" => 12
  }.freeze
  MAX_INSTALLMENTS = 360

  def initialize(plan)
    @plan = plan
  end

  def generate!
    property = @plan.property
    currency = property.account.currency
    extras_total = Property::MoneyRounding.round(@plan.extra_amount.to_d * @plan.extra_count.to_i, currency)
    remaining = Property::MoneyRounding.round(@plan.total_amount.to_d - @plan.down_payment.to_d - extras_total, currency)
    raise ArgumentError, "down payment and extra payments cannot exceed the total" if remaining.negative?
    raise ArgumentError, "extra payment count cannot exceed #{MAX_INSTALLMENTS}" if @plan.extra_count.to_i > MAX_INSTALLMENTS
    raise ArgumentError, "installment count must be positive" unless @plan.installment_count.to_i.positive?
    raise ArgumentError, "installment count cannot exceed #{MAX_INSTALLMENTS}" if @plan.installment_count.to_i > MAX_INSTALLMENTS

    desired = []
    each_desired_row(currency, remaining) { |attrs| desired << attrs }
    kept_rows = property.installments.generated.where("paid_amount > 0")
    desired_keys = desired.map { |attrs| [ attrs[:kind], attrs[:position] ] }
    if kept_rows.any? { |row| desired_keys.exclude?([ row.kind, row.position ]) }
      raise ArgumentError, I18n.t("property_installment_plans.update.paid_outside_schedule")
    end

    PropertyInstallment.transaction do
      kept = kept_rows.index_by { |row| [ row.kind, row.position ] }
      property.installments.generated.where(paid_amount: 0).destroy_all

      desired.each do |attrs|
        key = [ attrs[:kind], attrs[:position] ]
        existing = kept[key]
        if existing
          amount = [ attrs[:amount], existing.paid_amount.to_d ].max
          existing.update!(attrs.merge(amount: amount, property_installment_plan: @plan))
        else
          property.installments.create!(attrs.merge(property_installment_plan: @plan))
        end
      end

      kept.each do |key, installment|
        next if desired_keys.include?(key)

        installment.update!(property_installment_plan: @plan)
      end
    end
  end

  private
    def each_desired_row(currency, remaining)
      position = 0
      if @plan.down_payment.to_d.positive?
        yield(
          kind: "down_payment",
          label: I18n.t("property_installments.kinds.down_payment"),
          position: position,
          due_date: @plan.start_date,
          amount: Property::MoneyRounding.round(@plan.down_payment, currency),
          payee: @plan.payee,
          grace_period_days: @plan.grace_period_days
        )
        position += 1
      end

      amounts = remaining.positive? ? Property::MoneyRounding.split_exactly(remaining, @plan.installment_count, currency) : []
      months = FREQUENCIES.fetch(@plan.frequency)
      amounts.each_with_index do |amount, index|
        yield(
          kind: "installment",
          label: I18n.t("property_installments.kinds.installment_n", number: index + 1),
          position: position,
          due_date: @plan.start_date + ((index + 1) * months).months,
          amount: amount,
          payee: @plan.payee,
          grace_period_days: @plan.grace_period_days
        )
        position += 1
      end

      extra_count = @plan.extra_count.to_i
      return unless extra_count.positive? && @plan.extra_amount.to_d.positive?

      extra_months = FREQUENCIES.fetch(@plan.extra_frequency)
      extra_amount = Property::MoneyRounding.round(@plan.extra_amount, currency)
      extra_count.times do |index|
        yield(
          kind: "balloon",
          label: I18n.t("property_installments.kinds.balloon_n", number: index + 1),
          position: position,
          due_date: @plan.start_date + ((index + 1) * extra_months).months,
          amount: extra_amount,
          payee: @plan.payee,
          grace_period_days: @plan.grace_period_days
        )
        position += 1
      end
    end
end
