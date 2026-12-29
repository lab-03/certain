class PropertyPurchaseContract < ApplicationRecord
  DELAY_COMPENSATION_KINDS = %w[percent_of_unit_price_per_month fixed_per_month].freeze

  belongs_to :property

  validates :delivery_grace_period_days, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 730 }, allow_nil: true
  validates :delay_compensation_kind, inclusion: { in: DELAY_COMPENSATION_KINDS }, allow_blank: true
  validates :delay_compensation_value, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :delay_compensation_cap, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :assignment_min_paid_percent, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 100 }, allow_nil: true
  validates :assignment_transfer_fee, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validate :compensation_value_when_kind_present

  def delay_compensation_computable?
    delay_compensation_kind.present? && delay_compensation_value.present?
  end

  private
    def compensation_value_when_kind_present
      return if delay_compensation_kind.blank?
      return if delay_compensation_value.present?

      errors.add(:delay_compensation_value, :blank)
    end
end
