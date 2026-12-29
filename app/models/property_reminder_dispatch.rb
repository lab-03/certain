# Dedupes one reminder kind for one installment, due, or contract per user.
class PropertyReminderDispatch < ApplicationRecord
  KINDS = %w[
    installment_upcoming installment_due installment_overdue
    rent_upcoming rent_due rent_overdue
    contract_ending
  ].freeze

  belongs_to :user
  belongs_to :property_reminder_digest
  belongs_to :remindable, polymorphic: true

  validates :kind, inclusion: { in: KINDS }
  validates :remindable_id, uniqueness: { scope: [ :user_id, :remindable_type, :kind ] }
end
