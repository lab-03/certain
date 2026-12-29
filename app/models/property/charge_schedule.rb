# Turns a developer charge into installment rows so the charge uses the same
# payment, overdue, forecast, and portfolio path as the purchase schedule.
class Property::ChargeSchedule
  def initialize(charge)
    @charge = charge
  end

  def generate!
    raise ArgumentError, "charge already has installments" if @charge.installments.any?

    currency = @charge.property.account.currency
    amounts = Property::MoneyRounding.split_exactly(@charge.amount, @charge.installment_count, currency)
    start_on = @charge.first_due_date
    months = @charge.scheduled? ? Property::InstallmentSchedule::FREQUENCIES.fetch(@charge.frequency) : 0

    PropertyInstallment.transaction do
      amounts.each_with_index do |amount, index|
        @charge.property.installments.create!(
          property_developer_charge: @charge,
          kind: @charge.installment_kind,
          label: installment_label(index),
          position: index,
          due_date: start_on + (index * months).months,
          amount: amount,
          payee: @charge.payee,
          grace_period_days: @charge.grace_period_days,
          notes: @charge.notes
        )
      end
    end
  end

  private
    def installment_label(index)
      base = @charge.label.presence || I18n.t("property_developer_charges.kinds.#{@charge.kind}")
      return base unless @charge.scheduled?

      I18n.t("property_developer_charges.schedule_label", label: base, number: index + 1)
    end
end
