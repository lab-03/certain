class PropertyRentRaise < ApplicationRecord
  KINDS = Property::RentPricing::KINDS
  SOURCES = %w[one_off recurring].freeze

  belongs_to :property_rent_contract

  validates :effective_on, presence: true
  validates :kind, inclusion: { in: KINDS }
  validates :source, inclusion: { in: SOURCES }
  validates :value, numericality: { greater_than: 0 }
  validate :value_within_bounds
  validates :previous_rent, :resulting_rent, numericality: { greater_than: 0 }

  scope :one_off, -> { where(source: "one_off") }
  scope :chronological, -> { order(:effective_on, :created_at) }

  private
    def value_within_bounds
      return if value.blank?

      if kind == "percent" && value.to_d > 100
        errors.add(:value, :less_than_or_equal_to, count: 100)
      elsif kind == "fixed" && property_rent_contract && value.to_d > property_rent_contract.rent_amount.to_d * 10
        errors.add(:value, :less_than_or_equal_to, count: property_rent_contract.rent_amount.to_d * 10)
      end
    end
end
