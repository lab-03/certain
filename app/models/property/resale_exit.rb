# Assignment math for selling an off-plan or delivered unit. The buyer pays
# the seller the amount already paid plus any overprice, and takes over the
# remaining developer installments. Nothing here writes a transaction.
class Property::ResaleExit
  FEE_KINDS = %w[percent fixed].freeze
  TAX_BASES = %w[total_price upfront].freeze
  PRICE_BASES = %w[target_total_price overprice].freeze
  DEFAULT_TAX_PERCENT = BigDecimal("2.5")

  attr_reader :property, :inputs

  def initialize(property, inputs = {})
    @property = property
    @inputs = inputs.to_h.with_indifferent_access
  end

  def cost
    @cost ||= property.cost_of_ownership
  end

  def tracker
    @tracker ||= property.delivery_tracker
  end

  def paid_amount
    cost.paid_amount
  end

  def remaining_amount
    cost.remaining_amount
  end

  def extra_charges_paid
    cost.extra_charges_paid
  end

  def extra_charges_remaining
    cost.extra_charges_remaining
  end

  def fully_paid?
    remaining_amount.zero?
  end

  def price_basis
    return inputs[:price_basis].to_s if PRICE_BASES.include?(inputs[:price_basis].to_s)
    return "overprice" if inputs[:overprice].present? && inputs[:target_total_price].blank?
    return "target_total_price" if inputs[:target_total_price].present?

    "target_total_price"
  end

  def overprice
    if price_basis == "overprice"
      driving_amount
    elsif target_total_price
      target_total_price - paid_amount - remaining_amount
    end
  end

  def target_total_price
    if price_basis == "target_total_price"
      driving_amount
    elsif driving_amount
      paid_amount + remaining_amount + driving_amount
    end
  end

  def upfront_cash
    return if overprice.nil?

    paid_amount + overprice
  end

  def transfer_fee
    fee_amount(:transfer_fee_kind, :transfer_fee_value, default_kind: "fixed", default_value: default_transfer_fee)
  end

  def broker_commission
    fee_amount(:broker_kind, :broker_value, default_kind: "percent", default_value: 0)
  end

  def disposal_tax
    fee_amount(:tax_kind, :tax_value, default_kind: "percent", default_value: DEFAULT_TAX_PERCENT, base: tax_base_amount)
  end

  def transfer_fee_kind
    inputs[:transfer_fee_kind].presence || "fixed"
  end

  def transfer_fee_value
    inputs[:transfer_fee_value].present? ? inputs[:transfer_fee_value] : default_transfer_fee
  end

  def broker_kind
    inputs[:broker_kind].presence || "percent"
  end

  def broker_value
    inputs[:broker_value].present? ? inputs[:broker_value] : 0
  end

  def tax_kind
    inputs[:tax_kind].presence || "percent"
  end

  def tax_value
    inputs[:tax_value].present? ? inputs[:tax_value] : DEFAULT_TAX_PERCENT
  end

  # Exit costs for a later sale, using the same fee inputs as this calculator.
  def exit_costs(sale_price:, upfront:)
    return if sale_price.nil? || upfront.nil?

    transfer = fee_amount(:transfer_fee_kind, :transfer_fee_value, default_kind: "fixed", default_value: default_transfer_fee, base: sale_price)
    broker = fee_amount(:broker_kind, :broker_value, default_kind: "percent", default_value: 0, base: sale_price)
    tax_base_amount = tax_base == "upfront" ? upfront : sale_price
    tax = fee_amount(:tax_kind, :tax_value, default_kind: "percent", default_value: DEFAULT_TAX_PERCENT, base: tax_base_amount)
    transfer + broker + tax
  end

  def tax_base
    TAX_BASES.include?(inputs[:tax_base].to_s) ? inputs[:tax_base].to_s : "total_price"
  end

  def tax_base_amount
    tax_base == "upfront" ? upfront_cash : target_total_price
  end

  def net_proceeds
    return if upfront_cash.nil?

    upfront_cash - transfer_fee - broker_commission - disposal_tax
  end

  def profit
    return if net_proceeds.nil?

    net_proceeds - paid_amount
  end

  def eligible?
    tracker.assignment_eligible?
  end

  def blockers
    tracker.assignment_blockers
  end

  def snapshot
    {
      paid_amount: paid_amount,
      remaining_amount: remaining_amount,
      extra_charges_paid: extra_charges_paid,
      extra_charges_remaining: extra_charges_remaining,
      overprice: overprice,
      target_total_price: target_total_price,
      upfront_cash: upfront_cash,
      transfer_fee: transfer_fee,
      broker_commission: broker_commission,
      disposal_tax: disposal_tax,
      tax_base: tax_base,
      net_proceeds: net_proceeds,
      profit: profit,
      fully_paid: fully_paid?,
      eligible: eligible?,
      blockers: blockers
    }
  end

  private
    def driving_amount
      amount = submitted_driving_amount
      return amount unless carry_over_switched_basis?(amount)

      convert_amount(amount, from: inputs[:previous_price_basis].to_s, to: price_basis)
    end

    def submitted_driving_amount
      return decimal(:price_amount) if inputs[:price_amount].present?
      return decimal(:overprice) if price_basis == "overprice"

      decimal(:target_total_price)
    end

    def carry_over_switched_basis?(amount)
      previous_basis = inputs[:previous_price_basis].to_s
      return false unless PRICE_BASES.include?(previous_basis)
      return false if previous_basis == price_basis

      previous_amount = decimal(:previous_price_amount)
      amount.present? && previous_amount.present? && amount == previous_amount
    end

    def convert_amount(amount, from:, to:)
      return amount - paid_amount - remaining_amount if from == "target_total_price" && to == "overprice"
      return paid_amount + remaining_amount + amount if from == "overprice" && to == "target_total_price"

      amount
    end

    def decimal(key)
      value = inputs[key]
      return if value.blank?

      value.to_d
    end

    def default_transfer_fee
      tracker.assignment_terms[:transfer_fee]
    end

    def fee_amount(kind_key, value_key, default_kind:, default_value:, base: target_total_price)
      kind = inputs[kind_key].presence || default_kind
      value = inputs[value_key].present? ? inputs[value_key].to_d : default_value.to_d
      return BigDecimal("0") if value.nil?
      return value if kind.to_s == "fixed"
      return BigDecimal("0") if base.nil?

      Property::MoneyRounding.round(base * (value / 100), property.account.currency)
    end
end
