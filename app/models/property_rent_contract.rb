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
  has_many :property_attachments, as: :attachable, dependent: :destroy

  validates :tenant_name, presence: true
  validates :start_date, :end_date, presence: true
  validates :rent_amount, numericality: { greater_than: 0 }
  validates :payment_frequency, inclusion: { in: FREQUENCIES }
  validates :annual_increase_percent, numericality: { greater_than_or_equal_to: 0 }
  validates :security_deposit, numericality: { greater_than_or_equal_to: 0 }
  validates :status, inclusion: { in: STATUSES }
  validate :end_date_on_or_after_start_date
  validate :contract_span_within_limit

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
    status == "active" && end_date.present? && end_date >= as_of && end_date <= as_of + within
  end

  def annual_rent
    months = Property::RentSchedule::FREQUENCIES.fetch(payment_frequency)
    periods_per_year = 12 / months
    rent_amount.to_d * periods_per_year
  end

  private
    def end_date_on_or_after_start_date
      return if start_date.blank? || end_date.blank?
      return if end_date >= start_date

      errors.add(:end_date, :after_or_equal_to, date: start_date)
    end

    def contract_span_within_limit
      return if start_date.blank? || end_date.blank?
      return if end_date <= start_date + 30.years

      errors.add(:end_date, :less_than_or_equal_to, count: start_date + 30.years)
    end
end
