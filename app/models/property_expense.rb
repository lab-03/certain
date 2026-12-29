class PropertyExpense < ApplicationRecord
  CATEGORIES = %w[maintenance finishing utilities fees taxes other].freeze

  belongs_to :property
  has_many :property_attachments, as: :attachable, dependent: :destroy

  validates :category, inclusion: { in: CATEGORIES }
  validates :amount, numericality: { greater_than: 0 }
  validates :incurred_on, presence: true

  scope :chronological, -> { order(incurred_on: :desc, created_at: :desc) }
  scope :in_period, ->(from, to) { where(incurred_on: from..to) }
end
