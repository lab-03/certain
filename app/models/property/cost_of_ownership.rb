# Unit price, developer extras, and paid-versus-remaining figures for a
# property purchase. Extra charges stay on installment rows so a later
# resale calculator can reuse the same paid and remaining totals.
class Property::CostOfOwnership
  EXTRA_KINDS = PropertyInstallment::EXTRA_CHARGE_KINDS

  attr_reader :property

  def initialize(property)
    @property = property
  end

  def unit_price
    property.buying_price_amount
  end

  def extra_charges
    extra_installments.sum(BigDecimal("0")) { |installment| installment.amount.to_d }
  end

  def extra_charges_paid
    extra_installments.sum(BigDecimal("0")) { |installment| installment.paid_amount.to_d }
  end

  def extra_charges_remaining
    extra_installments.sum(BigDecimal("0"), &:remaining_amount)
  end

  def total_cost
    unit_price + extra_charges
  end

  def paid_amount
    installments.sum(BigDecimal("0")) { |installment| installment.paid_amount.to_d }
  end

  def remaining_amount
    property.remaining_installments_amount
  end

  def unit_price_paid
    unit_installments.sum(BigDecimal("0")) { |installment| installment.paid_amount.to_d }
  end

  def unit_price_remaining
    unit_installments.sum(BigDecimal("0"), &:remaining_amount)
  end

  def paid_percent
    return if total_cost.zero?

    ((paid_amount / total_cost) * 100).round(2)
  end

  def paid_percent_of_unit_price
    return if unit_price.zero?

    ((unit_price_paid / unit_price) * 100).round(2)
  end

  def charges_by_kind
    extra_installments.group_by(&:kind).map do |kind, rows|
      {
        kind: kind,
        amount: rows.sum(BigDecimal("0")) { |row| row.amount.to_d },
        paid_amount: rows.sum(BigDecimal("0")) { |row| row.paid_amount.to_d },
        remaining_amount: rows.sum(BigDecimal("0"), &:remaining_amount),
        status: charge_status(rows)
      }
    end
  end

  def assignment_snapshot
    {
      unit_price: unit_price,
      extra_charges: extra_charges,
      total_cost: total_cost,
      paid_amount: paid_amount,
      remaining_amount: remaining_amount,
      paid_percent: paid_percent,
      paid_percent_of_unit_price: paid_percent_of_unit_price,
      extra_charges_paid: extra_charges_paid,
      extra_charges_remaining: extra_charges_remaining
    }
  end

  private
    def installments
      @installments ||= property.installments.to_a
    end

    def extra_installments
      @extra_installments ||= installments.select { |installment| EXTRA_KINDS.include?(installment.kind) }
    end

    def unit_installments
      @unit_installments ||= installments.reject { |installment| EXTRA_KINDS.include?(installment.kind) }
    end

    def charge_status(rows)
      return "paid" if rows.all?(&:paid?)
      return "overdue" if rows.any? { |row| row.overdue? }
      return "partial" if rows.any? { |row| row.paid_amount.to_d.positive? }

      "pending"
    end
end
