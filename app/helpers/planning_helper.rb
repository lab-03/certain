module PlanningHelper
  def planning_bucket_errors(errors)
    errors.full_messages.to_sentence
  end

  def cash_raise_money(amount, currency)
    return t("cash_raise_calculators.show.amount_unavailable") if amount.nil?

    format_money(Money.new(amount, currency))
  end

  def visible_destination_id(bucket, allocator)
    account = bucket.destination_account
    return if account.nil?
    return unless allocator.destination_accounts.any? { |item| item.id == account.id }

    account.id
  end
end
