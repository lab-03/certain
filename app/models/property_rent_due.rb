class PropertyRentDue < ApplicationRecord
  belongs_to :property_rent_contract
  has_many :receipts, class_name: "PropertyRentReceipt", dependent: :destroy
  has_many :property_attachments, as: :attachable, dependent: :destroy

  validates :due_date, :period_start, :period_end, presence: true
  validates :amount, numericality: { greater_than: 0 }
  validates :received_amount, numericality: { greater_than_or_equal_to: 0 }

  scope :outstanding, -> { where("received_amount < amount") }
  scope :unpaid, -> { where(received_amount: 0) }
  scope :chronological, -> { order(:due_date, :created_at) }

  def property
    property_rent_contract.property
  end

  def remaining_amount
    [ amount.to_d - received_amount.to_d, BigDecimal("0") ].max
  end

  def paid?
    received_amount.to_d >= amount.to_d
  end

  def overdue?(as_of: Date.current)
    !paid? && due_date < as_of
  end

  def cancelled?
    !property_rent_contract.counts_due?(self)
  end

  def status(as_of: Date.current)
    return "cancelled" if cancelled?
    return "paid" if paid?
    return "overdue" if overdue?(as_of: as_of)
    return "partial" if received_amount.to_d.positive?

    "pending"
  end

  def days_until_due(as_of: Date.current)
    (due_date - as_of).to_i
  end

  def days_overdue(as_of: Date.current)
    return 0 unless overdue?(as_of: as_of)

    (as_of - due_date).to_i
  end

  def record_receipt!(amount:, received_on:, notes: nil, payment_method: nil, reference_number: nil)
    raise ArgumentError, I18n.t("property_rent_receipts.create.cancelled") if cancelled?

    receipt_amount = amount.to_d
    raise ArgumentError, "amount must be positive" unless receipt_amount.positive?

    with_lock do
      raise ArgumentError, "amount exceeds remaining balance" if receipt_amount > remaining_amount

      receipt = receipts.create!(amount: receipt_amount, received_on: received_on, notes: notes, payment_method: payment_method.presence, reference_number: reference_number.presence)
      update!(received_amount: received_amount.to_d + receipt_amount)
      receipt
    end
  end

  def refresh_received_amount!
    update!(received_amount: receipts.sum(:amount))
  end
end
