class PropertyRentRaise < ApplicationRecord
  KINDS = Property::RentPricing::KINDS
  SOURCES = %w[one_off recurring].freeze

  belongs_to :property_rent_contract

  validates :effective_on, presence: true
  validates :kind, inclusion: { in: KINDS }
  validates :source, inclusion: { in: SOURCES }
  validates :value, numericality: { greater_than: 0 }
  validates :previous_rent, :resulting_rent, numericality: { greater_than: 0 }

  scope :one_off, -> { where(source: "one_off") }
  scope :chronological, -> { order(:effective_on, :created_at) }
end
