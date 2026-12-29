class PropertyRentContract < ApplicationRecord
  include Encryptable

  STATUSES = %w[draft active ended cancelled].freeze
  FREQUENCIES = Property::RentSchedule::FREQUENCIES.keys.freeze

  if encryption_ready?
    encrypts :tenant_name
    encrypts :tenant_email
    encrypts :tenant_phone
  end

  belongs_to :property
  has_many :dues, class_name: "PropertyRentDue", dependent: :destroy
  has_many :rent_raises, class_name: "PropertyRentRaise", foreign_key: :property_rent_contract_id, dependent: :destroy, inverse_of: :property_rent_contract
  has_many :property_attachments, as: :attachable, dependent: :destroy
  belongs_to :renewed_from, class_name: "PropertyRentContract", optional: true
  has_one :renewal, class_name: "PropertyRentContract", foreign_key: :renewed_from_id, inverse_of: :renewed_from

  validates :tenant_name, presence: true
  validates :start_date, :end_date, presence: true
  validates :rent_amount, numericality: { greater_than: 0 }
  validates :payment_frequency, inclusion: { in: FREQUENCIES }
  validates :annual_increase_percent, numericality: { greater_than_or_equal_to: 0 }
  validates :raise_kind, inclusion: { in: Property::RentPricing::KINDS }
  validates :raise_value, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :raise_interval_months, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: 120 }
  validates :security_deposit, numericality: { greater_than_or_equal_to: 0 }
  validates :status, inclusion: { in: STATUSES }
  validate :end_date_on_or_after_start_date
  validate :contract_span_within_limit
  validate :renewal_chain_does_not_overlap
  before_validation :sync_raise_rule

  scope :active, -> { where(status: "active") }
  scope :historical, -> { where(status: %w[ended cancelled]) }
  scope :chronological, -> { order(start_date: :desc, created_at: :desc) }

  def generate_schedule!
    Property::RentSchedule.new(self).generate!
  end

  def collected_amount
    dues.sum(:received_amount)
  end

  def remaining_amount
    dues.sum(BigDecimal("0")) { |due| due.remaining_amount }
  end

  def overdue_amount(as_of: Date.current)
    dues.select { |due| due.overdue?(as_of: as_of) }.sum(BigDecimal("0"), &:remaining_amount)
  end

  def ending_soon?(as_of: Date.current, within: Property::Portfolio::EXPIRING_WITHIN_DAYS)
    in_effect?(as_of: as_of) && effective_end_date >= as_of && effective_end_date <= as_of + within
  end

  def effective_end_date
    termination_date || end_date
  end

  def in_effect?(as_of: Date.current)
    return false if status.in?(%w[draft cancelled])
    return false if start_date.blank? || effective_end_date.blank?

    start_date <= as_of && effective_end_date >= as_of
  end

  def manually_ended?
    termination_date.present?
  end

  def successor?
    id.present? && PropertyRentContract.exists?(renewed_from_id: id)
  end

  def renewal_dates_overlap?
    predecessor = renewed_from_id.present? ? PropertyRentContract.find_by(id: renewed_from_id) : nil
    return true if predecessor && start_date.present? && start_date <= predecessor.effective_end_date

    successor = id.present? ? PropertyRentContract.find_by(renewed_from_id: id) : nil
    successor.present? && effective_end_date.present? && successor.start_date.present? && effective_end_date >= successor.start_date
  end

  def counts_due?(due)
    return true if due.received_amount.to_d.positive?
    return false if termination_date.present? && due.due_date > termination_date

    true
  end

  def end_early!(termination_date: Date.current)
    raise ArgumentError, I18n.t("property_rent_contracts.end_contract.already_ended") if status == "ended" || self.termination_date.present?

    date = termination_date.is_a?(Date) ? termination_date : Date.iso8601(termination_date.to_s)
    raise ArgumentError, I18n.t("property_rent_contracts.end_contract.invalid_date") if date < start_date || date > end_date

    update!(status: "ended", termination_date: date)
  end

  def annual_rent
    months = Property::RentSchedule::FREQUENCIES.fetch(payment_frequency)
    periods_per_year = 12 / months
    current_rent * periods_per_year
  end

  def receipted_period_conflict?
    receipted = dues.where("received_amount > 0").to_a
    return false if receipted.empty?

    desired = Property::RentSchedule.new(self).periods
    receipted.any? do |due|
      desired.any? do |period|
        period[:due_date] != due.due_date && period[:period_start] <= due.period_end && period[:period_end] >= due.period_start
      end
    end
  end

  def pricing
    @pricing ||= Property::RentPricing.new(self)
  end

  def current_rent(as_of: Date.current)
    pricing.amount_on(as_of)
  end

  def apply_one_off_raise!(effective_on:, kind:, value:, notes: nil)
    effective_on = effective_on.is_a?(Date) ? effective_on : Date.iso8601(effective_on.to_s)
    if effective_on < start_date || effective_on > end_date
      raise ArgumentError, I18n.t("property_rent_raises.create.outside_contract")
    end

    preview = pricing.preview_one_off(effective_on: effective_on, kind: kind, value: value)
    with_lock do
      if rent_raises.one_off.exists?(effective_on: effective_on)
        raise ArgumentError, I18n.t("property_rent_raises.create.duplicate")
      end

      rent_raises.create!(
        effective_on: effective_on,
        kind: kind,
        value: value,
        source: "one_off",
        previous_rent: preview[:previous_rent],
        resulting_rent: preview[:resulting_rent],
        notes: notes
      )
      @pricing = nil
      refresh_unpaid_dues_from!(effective_on)
    end
  end

  def remove_one_off_raise!(rent_raise)
    raise ArgumentError, I18n.t("property_rent_raises.destroy.not_one_off") unless rent_raise.source == "one_off"

    with_lock do
      effective_on = rent_raise.effective_on
      rent_raise.destroy!
      rent_raises.reset
      @pricing = nil
      refresh_unpaid_dues_from!(effective_on)
    end
  end

  def refresh_unpaid_dues_from!(effective_on)
    currency = property.account.currency
    dues.unpaid.where("due_date >= ?", effective_on).find_each do |due|
      due.update!(amount: Property::MoneyRounding.round(pricing.amount_on(due.period_start), currency))
    end
  end

  def renew!(start_date:, end_date:, rent_amount:, annual_increase_percent: nil, raise_kind: nil, raise_value: nil, raise_interval_months: nil)
    renewal_start = start_date.is_a?(Date) ? start_date : Date.iso8601(start_date.to_s)
    if renewal_start <= effective_end_date
      raise ArgumentError, I18n.t("property_rent_contracts.renew.overlaps")
    end
    raise ArgumentError, I18n.t("property_rent_contracts.renew.already_renewed") if PropertyRentContract.exists?(renewed_from_id: id)

    transaction do
      update!(status: "ended") if status == "active" && effective_end_date < Date.current
      successor = property.rent_contracts.create!(
        tenant_name: tenant_name,
        tenant_email: tenant_email,
        tenant_phone: tenant_phone,
        start_date: start_date,
        end_date: end_date,
        rent_amount: rent_amount,
        payment_frequency: payment_frequency,
        annual_increase_percent: annual_increase_percent.nil? ? self.annual_increase_percent : annual_increase_percent,
        raise_kind: raise_kind.presence || self.raise_kind,
        raise_value: raise_value.nil? ? self.raise_value : raise_value,
        raise_interval_months: raise_interval_months.presence || self.raise_interval_months,
        security_deposit: security_deposit,
        status: "active",
        notes: notes,
        renewed_from: self
      )
      successor.generate_schedule!
      successor
    end
  rescue ActiveRecord::RecordNotUnique
    raise ArgumentError, I18n.t("property_rent_contracts.renew.already_renewed")
  end

  private
    def end_date_on_or_after_start_date
      return if start_date.blank? || end_date.blank?
      return if end_date >= start_date

      errors.add(:end_date, :after_or_equal_to, date: start_date)
    end

    def end_date_was_or_current
      end_date
    end

    def sync_raise_rule
      self.raise_kind = "percent" if raise_kind.blank?
      self.raise_interval_months = 12 if raise_interval_months.blank?
      if raise_kind == "percent"
        self.raise_value = annual_increase_percent if raise_value.blank? || (annual_increase_percent_changed? && !raise_value_changed?)
        self.annual_increase_percent = raise_value if raise_value.present? && raise_interval_months.to_i == 12
      end
    end

    def renewal_chain_does_not_overlap
      if renewed_from && start_date.present? && start_date <= renewed_from.effective_end_date
        errors.add(:start_date, :greater_than, count: renewed_from.effective_end_date)
      end
      successor = id.present? ? PropertyRentContract.find_by(renewed_from_id: id) : nil
      return if successor.nil? || effective_end_date.blank? || successor.start_date.blank?
      return if effective_end_date < successor.start_date

      errors.add(:end_date, :less_than, count: successor.start_date)
    end

    def contract_span_within_limit
      return if start_date.blank? || end_date.blank?
      return if end_date <= start_date + 30.years

      errors.add(:end_date, :less_than_or_equal_to, count: start_date + 30.years)
    end
end
