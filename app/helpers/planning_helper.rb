module PlanningHelper
  def planning_bucket_errors(errors)
    errors.full_messages.to_sentence
  end

  def visible_destination_id(bucket, allocator)
    account = bucket.destination_account
    return if account.nil?
    return unless allocator.destination_accounts.any? { |item| item.id == account.id }

    account.id
  end
end
