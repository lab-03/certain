class PropertyInstallment < ApplicationRecord
  KINDS = %w[down_payment installment balloon maintenance_deposit club_membership garage utility_meters handover_fees delivery one_off].freeze
  GENERATED_KINDS = %w[down_payment installment balloon].freeze
  EXTRA_CHARGE_KINDS = %w[maintenance_deposit club_membership garage utility_meters handover_fees delivery one_off].freeze
  PAYMENT_METHODS = %w[cheque bank_transfer cash other].freeze

  belongs_to :property
  belongs_to :property_installment_plan, optional: true
  belongs_to :property_developer_charge, optional: true
  has_many :payments, class_name: "PropertyInstallmentPayment", dependent: :destroy
  has_many :cheques, class_name: "PropertyCheque", dependent: :nullify
  has_many :developer_receipts, class_name: "PropertyDeveloperReceipt", dependent: :nullify
  has_many :property_attachments, as: :attachable, dependent: :destroy

  validates :kind, inclusion: { in: KINDS }
  validates :due_date, presence: true
  validates :amount, numericality: { greater_than: 0 }
  validates :paid_amount, numericality: { greater_than_or_equal_to: 0 }
  validate :paid_amount_within_amount

  scope :generated, -> { where(kind: GENERATED_KINDS) }
  scope :outstanding, -> { where("paid_amount < amount") }
  scope :chronological, -> { order(:due_date, :position, :created_at) }

  attr_accessor :skip_charge_sync

  after_update :sync_developer_charge, if: :sync_developer_charge?
  after_destroy :sync_developer_charge, unless: :skip_charge_sync

  def remaining_amount
    [ amount.to_d - paid_amount.to_d, BigDecimal("0") ].max
  end

  def paid?
    paid_amount.to_d >= amount.to_d
  end

  def partial?
    paid_amount.to_d.positive? && !paid?
  end

  def grace_ends_on
    due_date + grace_period_days.to_i
  end

  def overdue?(as_of: Date.current)
    !paid? && as_of > grace_ends_on
  end

  def in_grace?(as_of: Date.current)
    !paid? && due_date < as_of && as_of <= grace_ends_on
  end

  def days_until_due(as_of: Date.current)
    (due_date - as_of).to_i
  end

  def days_overdue(as_of: Date.current)
    return 0 unless overdue?(as_of: as_of)

    (as_of - grace_ends_on).to_i
  end

  def status(as_of: Date.current)
    return "paid" if paid?
    return "overdue" if overdue?(as_of: as_of)
    return "grace" if in_grace?(as_of: as_of)
    return "partial" if partial?

    "pending"
  end

  def record_payment!(amount:, paid_on:, notes: nil, payment_method: nil, reference_number: nil, payee: nil)
    payment_amount = amount.to_d
    raise ArgumentError, "amount must be positive" unless payment_amount.positive?

    with_lock do
      raise ArgumentError, "amount exceeds remaining balance" if payment_amount > remaining_amount

      payment = payments.create!(
        amount: payment_amount,
        paid_on: paid_on,
        notes: notes,
        payment_method: payment_method.presence,
        reference_number: reference_number.presence,
        payee: payee.presence || self.payee
      )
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
    def sync_developer_charge?
      !skip_charge_sync && property_developer_charge_id.present? && (saved_change_to_amount? || saved_change_to_due_date?)
    end

    def sync_developer_charge
      property_developer_charge&.refresh_from_installments!
    end

    def paid_amount_within_amount
      return if amount.blank? || paid_amount.blank?
      return if paid_amount.to_d <= amount.to_d

      errors.add(:paid_amount, :less_than_or_equal_to, count: amount)
    end
end
