class PropertyDeveloperCharge < ApplicationRecord
  KINDS = %w[maintenance_deposit club_membership garage utility_meters handover_fees delivery other].freeze
  FREQUENCIES = Property::InstallmentSchedule::FREQUENCIES.keys.freeze
  INSTALLMENT_KIND_FOR = {
    "maintenance_deposit" => "maintenance_deposit",
    "club_membership" => "club_membership",
    "garage" => "garage",
    "utility_meters" => "utility_meters",
    "handover_fees" => "handover_fees",
    "delivery" => "delivery",
    "other" => "one_off"
  }.freeze
  REUSABLE_KINDS = %w[maintenance_deposit delivery].freeze

  belongs_to :property
  has_many :installments, class_name: "PropertyInstallment", dependent: :nullify

  validates :kind, inclusion: { in: KINDS }
  validates :amount, numericality: { greater_than: 0 }
  validates :installment_count, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: Property::InstallmentSchedule::MAX_INSTALLMENTS }
  validates :grace_period_days, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 90 }
  validates :frequency, inclusion: { in: FREQUENCIES }, allow_blank: true
  validate :due_date_or_schedule
  validate :frequency_when_scheduled

  scope :chronological, -> { order(:created_at, :id) }

  def installment_kind
    INSTALLMENT_KIND_FOR.fetch(kind)
  end

  def scheduled?
    installment_count.to_i > 1
  end

  def first_due_date
    due_date.presence || start_date
  end

  # Reuse an unlinked maintenance deposit or delivery payment only when its
  # total already matches the amount entered. Other kinds always create their
  # own schedule rows, and the typed amount is never replaced.
  def adopt_existing_or_generate!
    orphans = reusable_orphan_installments
    if orphans.any?
      adopt!(orphans)
    else
      generate_schedule!
    end
  end

  def generate_schedule!
    Property::ChargeSchedule.new(self).generate!
  end

  # Installment rows are the source of truth for the charge total.
  def schedule_amount
    rows = installments.to_a
    return amount.to_d if rows.empty?

    rows.sum(BigDecimal("0")) { |installment| installment.amount.to_d }
  end

  def schedule_count
    installments.size
  end

  def paid_amount
    installments.sum(BigDecimal("0")) { |installment| installment.paid_amount.to_d }
  end

  def remaining_amount
    installments.sum(BigDecimal("0"), &:remaining_amount)
  end

  def paid?
    installments.any? && installments.all?(&:paid?)
  end

  def payment_status(as_of: Date.current)
    return "pending" if installments.none?
    return "paid" if paid?
    return "overdue" if installments.any? { |installment| installment.overdue?(as_of: as_of) }
    return "partial" if paid_amount.positive?

    "pending"
  end

  def destroy_if_unpaid!
    raise ArgumentError, I18n.t("property_developer_charges.destroy.cannot_delete_paid") if installments.any? { |installment| installment.payments.any? }

    transaction do
      installments.each do |installment|
        installment.skip_charge_sync = true
        installment.destroy!
      end
      destroy!
    end
  end

  def refresh_from_installments!
    rows = installments.reload.chronological.to_a
    if rows.empty?
      destroy!
      return
    end

    update!(
      amount: rows.sum(BigDecimal("0")) { |installment| installment.amount.to_d },
      installment_count: rows.size,
      due_date: rows.first.due_date,
      start_date: rows.first.due_date
    )
  end

  private
    def reusable_orphan_installments
      return [] unless REUSABLE_KINDS.include?(kind)

      orphans = property.installments.where(kind: installment_kind, property_developer_charge_id: nil).chronological.to_a
      return [] if orphans.empty?
      return [] unless orphans.sum(BigDecimal("0")) { |installment| installment.amount.to_d } == amount.to_d

      orphans
    end

    def adopt!(orphans)
      transaction do
        orphans.each { |installment| installment.update!(property_developer_charge: self) }
        refresh_from_installments!
      end
    end

    def due_date_or_schedule
      return if first_due_date.present?

      errors.add(:due_date, :blank)
    end

    def frequency_when_scheduled
      return unless scheduled?
      return if frequency.present? && start_date.present?

      errors.add(:frequency, :blank) if frequency.blank?
      errors.add(:start_date, :blank) if start_date.blank?
    end
end
