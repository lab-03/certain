class PropertyComparable < ApplicationRecord
  PRICING_KINDS = %w[cash installment].freeze
  DELIVERY_STATUSES = %w[off_plan under_construction delivered].freeze

  belongs_to :property

  validates :price, numericality: { greater_than: 0 }
  validates :area_sqm, numericality: { greater_than: 0 }
  validates :listed_on, presence: true
  validates :pricing_kind, inclusion: { in: PRICING_KINDS }
  validates :finishing, inclusion: { in: Property::FINISHING_STATUSES }, allow_blank: true
  validates :delivery_status, inclusion: { in: DELIVERY_STATUSES }, allow_blank: true
  validates :upfront_amount, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :remaining_term_months, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validate :source_url_is_http
  validate :installment_fields_when_needed

  scope :chronological, -> { order(listed_on: :desc, created_at: :desc) }
  scope :included, -> { where(excluded: false) }
  scope :cash, -> { where(pricing_kind: "cash") }
  scope :installment, -> { where(pricing_kind: "installment") }

  def price_per_sqm
    return if area_sqm.to_d.zero?

    currency = property.account.currency
    Property::MoneyRounding.round(price.to_d / area_sqm.to_d, currency)
  end

  private
    def source_url_is_http
      return if source_url.blank?

      uri = URI.parse(source_url)
      return if uri.is_a?(URI::HTTP) && uri.host.present?

      errors.add(:source_url, :invalid)
    rescue URI::InvalidURIError
      errors.add(:source_url, :invalid)
    end

    def installment_fields_when_needed
      return unless pricing_kind == "installment"
      return if upfront_amount.present? && remaining_term_months.present?

      errors.add(:upfront_amount, :blank) if upfront_amount.blank?
      errors.add(:remaining_term_months, :blank) if remaining_term_months.blank?
    end
end
