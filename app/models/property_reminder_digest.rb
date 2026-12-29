# One grouped morning reminder for a user on a local calendar date.
# Item keys are stored so send-time checks can drop paid, cancelled, or
# inaccessible rows without putting amounts or tenant names on the lock screen.
class PropertyReminderDigest < ApplicationRecord
  belongs_to :user
  has_many :dispatches, class_name: "PropertyReminderDispatch", dependent: :destroy
  has_many :push_deliveries, dependent: :destroy

  validates :local_date, :path, presence: true
  validates :local_date, uniqueness: { scope: :user_id }

  def still_relevant?
    remaining_items.any?
  end

  def remaining_items
    Property::Reminders.new(user).remaining_items(items)
  end

  def notification_path
    Property::Reminders.path_for(remaining_items)
  end
end
