class PropertyInstallmentPlan < ApplicationRecord
  FREQUENCIES = Property::InstallmentSchedule::FREQUENCIES.keys.freeze

  belongs_to :property
  has_many :installments, class_name: "PropertyInstallment", dependent: :nullify

  validates :total_amount, numericality: { greater_than: 0 }
  validates :down_payment, numericality: { greater_than_or_equal_to: 0 }
  validates :frequency, inclusion: { in: FREQUENCIES }
  validates :installment_count, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: Property::InstallmentSchedule::MAX_INSTALLMENTS }
  validates :start_date, presence: true
  validates :grace_period_days, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 90 }
  validates :extra_amount, numericality: { greater_than_or_equal_to: 0 }
  validates :extra_count, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: Property::InstallmentSchedule::MAX_INSTALLMENTS }
  validates :extra_frequency, inclusion: { in: FREQUENCIES }, allow_blank: true
  validate :down_payment_within_total
  validate :extras_within_total
  validate :extra_frequency_when_extras_present

  def generate_schedule!
    Property::InstallmentSchedule.new(self).generate!
  end

  private
    def down_payment_within_total
      return if total_amount.blank? || down_payment.blank?
      return if down_payment.to_d <= total_amount.to_d

      errors.add(:down_payment, :less_than_or_equal_to, count: total_amount)
    end

    def extras_within_total
      return if total_amount.blank?

      extras = extra_amount.to_d * extra_count.to_i
      return if down_payment.to_d + extras <= total_amount.to_d

      errors.add(:extra_amount, :less_than_or_equal_to, count: total_amount)
    end

    def extra_frequency_when_extras_present
      return if extra_count.to_i.zero? && extra_amount.to_d.zero?
      return if extra_frequency.present? && extra_amount.to_d.positive? && extra_count.to_i.positive?

      errors.add(:extra_frequency, :blank)
    end
end
