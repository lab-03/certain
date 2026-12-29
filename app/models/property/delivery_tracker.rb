# Delivery lateness, estimated delay compensation, and assignment eligibility.
# Late-payment penalty terms are stored as contract facts and are never
# turned into interest or added to remaining balances.
class Property::DeliveryTracker
  attr_reader :property, :as_of

  def initialize(property, as_of: Date.current)
    @property = property
    @as_of = as_of
  end

  def contract
    property.purchase_contract
  end

  def cost
    @cost ||= property.cost_of_ownership
  end

  def contractual_delivery_date
    contract&.contractual_delivery_date.presence || property.delivery_date
  end

  def delivery_grace_period_days
    contract&.delivery_grace_period_days.to_i
  end

  def deadline
    return if contractual_delivery_date.blank?

    contractual_delivery_date + delivery_grace_period_days
  end

  def handover_date
    contract&.handover_date
  end

  def measured_on
    handover_date.presence || as_of
  end

  def late?
    deadline.present? && measured_on > deadline
  end

  def days_late
    return 0 unless late?

    (measured_on - deadline).to_i
  end

  # A started 30-day period counts as one month of delay.
  def months_late
    return 0 unless late?

    ((days_late - 1) / 30) + 1
  end

  def estimated_compensation
    return BigDecimal("0") unless late?
    return unless contract&.delay_compensation_computable?

    raw = case contract.delay_compensation_kind
    when "percent_of_unit_price_per_month"
      cost.unit_price * (contract.delay_compensation_value.to_d / 100) * months_late
    when "fixed_per_month"
      contract.delay_compensation_value.to_d * months_late
    else
      return
    end

    currency = property.account.currency
    rounded = Property::MoneyRounding.round(raw, currency)
    cap = contract.delay_compensation_cap
    cap.present? ? [ rounded, cap.to_d ].min : rounded
  end

  def assignment_eligible?
    assignment_blockers.empty?
  end

  def assignment_blockers
    blockers = []
    min_percent = contract&.assignment_min_paid_percent
    paid_percent = cost.paid_percent
    if min_percent.present? && (paid_percent.nil? || paid_percent < min_percent.to_d)
      blockers << :min_paid_percent
    end
    if contract&.assignment_requires_developer_approval && !contract.assignment_developer_approved
      blockers << :developer_approval
    end
    blockers
  end

  def assignment_terms
    {
      min_paid_percent: contract&.assignment_min_paid_percent,
      transfer_fee: contract&.assignment_transfer_fee,
      requires_developer_approval: contract&.assignment_requires_developer_approval,
      developer_approved: contract&.assignment_developer_approved,
      conditions: contract&.assignment_conditions,
      eligible: assignment_eligible?,
      blockers: assignment_blockers
    }.merge(cost.assignment_snapshot)
  end
end
