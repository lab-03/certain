class PropertyInstallmentPlan < ApplicationRecord
  FREQUENCIES = Property::InstallmentSchedule::FREQUENCIES.keys.freeze

  belongs_to :property
  has_many :installments, class_name: "PropertyInstallment", dependent: :nullify

  validates :total_amount, numericality: { greater_than: 0 }
  validates :down_payment, numericality: { greater_than_or_equal_to: 0 }
  validates :frequency, inclusion: { in: FREQUENCIES }
  validates :installment_count, numericality: { only_integer: true, greater_than: 0, less_than_or_equal_to: Property::InstallmentSchedule::MAX_INSTALLMENTS }
  validates :start_date, presence: true
  validate :down_payment_within_total

  def generate_schedule!
    Property::InstallmentSchedule.new(self).generate!
  end

  private
    def down_payment_within_total
      return if total_amount.blank? || down_payment.blank?
      return if down_payment.to_d <= total_amount.to_d

      errors.add(:down_payment, :less_than_or_equal_to, count: total_amount)
    end
end
