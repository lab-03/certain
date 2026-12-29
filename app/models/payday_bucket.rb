class PaydayBucket < ApplicationRecord
  DEFAULTS = [
    { name: "Needs", percent: 50 },
    { name: "Wants", percent: 30 },
    { name: "Investments", percent: 20 }
  ].freeze
  PERCENT_FORMAT = /\A\d+(\.\d+)?\z/
  MAX_BUCKETS = 12

  belongs_to :family
  belongs_to :destination_account, class_name: "Account", optional: true
  has_many :payday_checklist_items, dependent: :destroy

  validates :name, presence: true, length: { maximum: 80 }
  validates :percent, numericality: { greater_than: 0, less_than_or_equal_to: 100 }
  validates :position, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

  scope :ordered, -> { order(:position, :created_at) }

  def self.for_family(family)
    existing = family.payday_buckets.ordered.to_a
    return existing if existing.any?

    DEFAULTS.each_with_index.map do |attrs, index|
      new(family: family, name: attrs[:name], percent: attrs[:percent], position: index)
    end
  end
end
