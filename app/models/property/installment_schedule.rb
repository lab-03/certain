# Builds an interest-free purchase schedule: an optional down payment, then
# equal installments whose rounded amounts add up to the remaining balance.
class Property::InstallmentSchedule
  FREQUENCIES = {
    "monthly" => 1,
    "quarterly" => 3,
    "semi_annual" => 6,
    "annual" => 12
  }.freeze

  def initialize(plan)
    @plan = plan
  end

  def generate!
    property = @plan.property
    currency = property.account.currency
    remaining = Property::MoneyRounding.round(@plan.total_amount.to_d - @plan.down_payment.to_d, currency)
    raise ArgumentError, "down payment cannot exceed the total" if remaining.negative?
    raise ArgumentError, "installment count must be positive" unless @plan.installment_count.to_i.positive?

    PropertyInstallment.transaction do
      property.installments.generated.destroy_all

      position = 0
      if @plan.down_payment.to_d.positive?
        property.installments.create!(
          property_installment_plan: @plan,
          kind: "down_payment",
          label: I18n.t("property_installments.kinds.down_payment"),
          position: position,
          due_date: @plan.start_date,
          amount: Property::MoneyRounding.round(@plan.down_payment, currency)
        )
        position += 1
      end

      amounts = remaining.positive? ? Property::MoneyRounding.split_exactly(remaining, @plan.installment_count, currency) : []
      months = FREQUENCIES.fetch(@plan.frequency)
      amounts.each_with_index do |amount, index|
        property.installments.create!(
          property_installment_plan: @plan,
          kind: "installment",
          label: I18n.t("property_installments.kinds.installment_n", number: index + 1),
          position: position,
          due_date: @plan.start_date + ((index + 1) * months).months,
          amount: amount
        )
        position += 1
      end
    end
  end
end
