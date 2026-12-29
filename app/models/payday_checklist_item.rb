class PaydayChecklistItem < ApplicationRecord
  belongs_to :family
  belongs_to :payday_bucket

  validates :source_key, presence: true
  validates :payday_bucket_id, uniqueness: { scope: [ :family_id, :source_key ] }
end
