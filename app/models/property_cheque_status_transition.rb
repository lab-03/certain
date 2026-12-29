class PropertyChequeStatusTransition < ApplicationRecord
  belongs_to :property_cheque

  validates :to_status, inclusion: { in: PropertyCheque::STATUSES }
  validates :from_status, inclusion: { in: PropertyCheque::STATUSES }, allow_nil: true
  validates :changed_on, presence: true

  scope :chronological, -> { order(:changed_on, :created_at) }
end
