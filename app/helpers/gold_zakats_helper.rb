module GoldZakatsHelper
  def format_gold_grams(grams)
    return t("gold_zakats.show.unavailable") if grams.nil?

    t("gold_zakats.show.grams_value", grams: number_with_precision(grams, precision: 4, strip_insignificant_zeros: true))
  end

  def format_gold_egp(amount)
    return t("gold_zakats.show.unavailable") if amount.nil?

    format_money(Money.new(amount, Gold::ZakatCalculator::CURRENCY))
  end

  def gold_holding_weight(holding)
    if holding.gold_pound?
      t("gold_zakats.show.coins_value", count: number_with_precision(holding.coin_quantity, precision: 2, strip_insignificant_zeros: true))
    else
      format_gold_grams(holding.weight_grams)
    end
  end

  def gold_hawl_status(holding)
    return t("gold_zakats.show.hawl_exempt") if holding.exempt
    return t("gold_zakats.show.unavailable") if holding.hawl_due_date.blank?

    if holding.hawl_met
      if holding.hawl_days_overdue.to_i.zero?
        t("gold_zakats.show.hawl_due_now", date: l(holding.hawl_due_date, format: :long))
      else
        t("gold_zakats.show.hawl_overdue", count: holding.hawl_days_overdue, date: l(holding.hawl_due_date, format: :long))
      end
    else
      t("gold_zakats.show.hawl_remaining", count: holding.hawl_days_remaining, date: l(holding.hawl_due_date, format: :long))
    end
  end
end
