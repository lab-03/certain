# Comparable listings for one property. Cash and installment comps stay
# separate so a suggested value is not mixed across pricing kinds.
class Property::MarketComps
  attr_reader :property

  def initialize(property)
    @property = property
  end

  def comps
    property.comparables.chronological
  end

  def suggested_cash_value
    suggested_value(included_cash)
  end

  def suggested_installment_value
    suggested_value(included_installment)
  end

  def suggested_cash_price_per_sqm
    median_price_per_sqm(included_cash)
  end

  def suggested_installment_price_per_sqm
    median_price_per_sqm(included_installment)
  end

  def starting_price
    suggested_cash_value || suggested_installment_value
  end

  private
    def included_cash
      comps.included.cash.select { |comp| comp.price_per_sqm.present? }
    end

    def included_installment
      comps.included.installment.select { |comp| comp.price_per_sqm.present? }
    end

    def median_price_per_sqm(rows)
      values = rows.map(&:price_per_sqm).compact.sort
      return if values.empty?

      mid = values.size / 2
      median = values.size.odd? ? values[mid] : (values[mid - 1] + values[mid]) / 2
      Property::MoneyRounding.round(median, property.account.currency)
    end

    def suggested_value(rows)
      ppsqm = median_price_per_sqm(rows)
      area = property.area_in_sqm
      return if ppsqm.nil? || area.nil? || area.zero?

      Property::MoneyRounding.round(ppsqm * area, property.account.currency)
    end
end
