class PropertyInstallment < ApplicationRecord
  KINDS = %w[down_payment installment maintenance_deposit delivery one_off].freeze
  GENERATED_KINDS = %w[down_payment installment].freeze

  belongs_to :property
  belongs_to :property_installment_plan, optional: true
  has_many :payments, class_name: "PropertyInstallmentPayment", dependent: :destroy
  has_many :property_attachments, as: :attachable, dependent: :destroy

  validates :kind, inclusion: { in: KINDS }
  validates :due_date, presence: true
  validates :amount, numericality: { greater_than: 0 }
  validates :paid_amount, numericality: { greater_than_or_equal_to: 0 }
  validate :paid_amount_within_amount

  scope :generated, -> { where(kind: GENERATED_KINDS) }
  scope :outstanding, -> { where("paid_amount < amount") }
  scope :chronological, -> { order(:due_date, :position, :created_at) }

  def remaining_amount
    [ amount.to_d - paid_amount.to_d, BigDecimal("0") ].max
  end

  def paid?
    paid_amount.to_d >= amount.to_d
  end

  def partial?
    paid_amount.to_d.positive? && !paid?
  end

  def overdue?(as_of: Date.current)
    !paid? && due_date < as_of
  end

  def status(as_of: Date.current)
    return "paid" if paid?
    return "overdue" if overdue?(as_of: as_of)
    return "partial" if partial?

    "pending"
  end

  def record_payment!(amount:, paid_on:, notes: nil)
    payment_amount = amount.to_d
    raise ArgumentError, "amount must be positive" unless payment_amount.positive?

    with_lock do
      raise ArgumentError, "amount exceeds remaining balance" if payment_amount > remaining_amount

      payment = payments.create!(amount: payment_amount, paid_on: paid_on, notes: notes)
      update!(paid_amount: paid_amount.to_d + payment_amount)
      payment
    end
  end

  def editable_amount_floor
    paid_amount.to_d
  end

  def refresh_paid_amount!
    update!(paid_amount: payments.sum(:amount))
  end

  private
    def paid_amount_within_amount
      return if amount.blank? || paid_amount.blank?
      return if paid_amount.to_d <= amount.to_d

      errors.add(:paid_amount, :less_than_or_equal_to, count: amount)
    end
end
