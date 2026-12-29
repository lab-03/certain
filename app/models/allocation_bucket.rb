class AllocationBucket < ApplicationRecord
  PERCENT_FORMAT = /\A\d+(\.\d+)?\z/
  MAX_BUCKETS = 12

  belongs_to :family
  has_many :allocation_mappings, dependent: :destroy

  validates :name, presence: true, length: { maximum: 80 }
  validates :target_percent, numericality: { greater_than: 0, less_than_or_equal_to: 100 }
  validates :position, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

  scope :ordered, -> { order(:position, :created_at) }
end
