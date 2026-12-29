# Fans out morning property-payment reminders in each family's time zone.
class DeliverPropertyRemindersJob < ApplicationJob
  queue_as :scheduled
  sidekiq_options lock: :until_executed, on_conflict: :log

  def perform
    Property::Reminders.deliver_due!
  end
end
