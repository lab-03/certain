module PlanningHelper
  def planning_bucket_errors(errors)
    errors.full_messages.to_sentence
  end

  def cash_raise_money(amount, currency)
    return t("cash_raise_calculators.show.amount_unavailable") if amount.nil?

    format_money(Money.new(amount, currency))
  end

  def inflation_return_value(view, currency)
    return t("inflation_returns.show.unavailable") unless view&.available

    case view.key
    when :gold
      t("inflation_returns.show.gold_grams", grams: view.end_value.round(3))
    when :usd
      format_money(Money.new(view.end_value, "USD"))
    else
      format_money(Money.new(view.end_value, currency))
    end
  end

  def inflation_return_amount(amount, view_key, currency)
    return t("inflation_returns.show.unavailable") if amount.nil?

    case view_key
    when :gold
      t("inflation_returns.show.gold_grams", grams: amount.round(3))
    when :usd
      format_money(Money.new(amount, "USD"))
    else
      format_money(Money.new(amount, currency))
    end
  end

  def visible_destination_id(bucket, allocator)
    account = bucket.destination_account
    return if account.nil?
    return unless allocator.destination_accounts.any? { |item| item.id == account.id }

    account.id
  end
end
