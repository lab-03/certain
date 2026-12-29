module CashRunwaysHelper
  def runway_label(months, horizon)
    if months >= horizon
      t("cash_runways.show.runway_covers_horizon", count: horizon)
    else
      t("cash_runways.show.runway_months", count: months)
    end
  end

  def month_status_label(month)
    if month.below_zero
      t("cash_runways.show.status_below_zero")
    elsif month.below_buffer
      t("cash_runways.show.status_below_buffer")
    else
      t("cash_runways.show.status_ok")
    end
  end
end
