# Hold, rent, or sell comparison for one property. Figures stay in the
# property currency. Nothing here discounts cash or writes a transaction.
# Gold, USD, and EGP cash paths use user-entered yearly rates labeled as
# assumptions.
class Property::ScenarioComparison
  DEFAULT_HORIZON_YEARS = 5
  MAX_HORIZON_YEARS = 30

  attr_reader :property, :inputs, :as_of

  def initialize(property, inputs = {}, as_of: Date.current)
    @property = property
    @inputs = inputs.to_h.with_indifferent_access
    @as_of = as_of
  end

  def resale
    @resale ||= property.resale_exit(resale_inputs)
  end

  def horizon_years
    years = inputs[:scenario_horizon_years].presence || inputs[:horizon_years].presence || DEFAULT_HORIZON_YEARS
    years.to_i.clamp(1, MAX_HORIZON_YEARS)
  end

  def horizon_end
    as_of + horizon_years.years
  end

  def finishing_cost
    decimal(:scenario_finishing_cost) || BigDecimal("0")
  end

  def furnishing_cost
    decimal(:scenario_furnishing_cost) || BigDecimal("0")
  end

  def monthly_rent
    decimal(:scenario_monthly_rent) || suggested_monthly_rent
  end

  def vacancy_months
    value = decimal(:scenario_vacancy_months)
    return BigDecimal("0") if value.nil?

    [ [ value, BigDecimal("0") ].max, BigDecimal("12") ].min
  end

  def management_cut_percent
    decimal(:scenario_management_cut) || BigDecimal("0")
  end

  def appreciation_percent
    decimal(:scenario_appreciation_percent) || suggested_appreciation_percent || BigDecimal("0")
  end

  def suggested_appreciation_percent
    valuation_history_appreciation || comps_appreciation
  end

  def appreciation_source
    return "entered" if decimal(:scenario_appreciation_percent)
    return "valuation_history" if valuation_history_appreciation
    return "comps" if comps_appreciation

    "none"
  end

  def egp_cash_rate
    decimal(:scenario_egp_rate) || BigDecimal("0")
  end

  def gold_rate
    decimal(:scenario_gold_rate)
  end

  def usd_rate
    decimal(:scenario_usd_rate)
  end

  def current_value
    property.account.balance.to_d
  end

  def end_property_value
    grow(current_value, appreciation_percent, horizon_years)
  end

  def remaining_due_in_horizon
    outstanding_installments.sum(BigDecimal("0")) do |installment|
      installment.due_date <= horizon_end ? installment.remaining_amount : 0
    end
  end

  def remaining_after_horizon
    outstanding_installments.sum(BigDecimal("0")) do |installment|
      installment.due_date > horizon_end ? installment.remaining_amount : 0
    end
  end

  def yearly_ownership_cost
    forecast = property.forecast(as_of: as_of, months: 12)
    Property::MoneyRounding.round(forecast.monthly_expense_estimate * 12, currency)
  end

  def ownership_costs
    Property::MoneyRounding.round(yearly_ownership_cost * horizon_years, currency)
  end

  def occupied_months_per_year
    BigDecimal("12") - vacancy_months
  end

  def yearly_gross_rent
    return BigDecimal("0") if monthly_rent.nil?

    Property::MoneyRounding.round(monthly_rent * occupied_months_per_year, currency)
  end

  def yearly_management_fee
    Property::MoneyRounding.round(yearly_gross_rent * (management_cut_percent / 100), currency)
  end

  def yearly_net_rent
    yearly_gross_rent - yearly_management_fee
  end

  def sell
    proceeds = resale.net_proceeds
    {
      key: "sell",
      cash_in: proceeds || BigDecimal("0"),
      cash_out: BigDecimal("0"),
      end_value: proceeds,
      cash_flows: sell_cash_flows(proceeds)
    }
  end

  def future_sale_upfront
    end_property_value - remaining_after_horizon
  end

  def future_exit_costs
    resale.exit_costs(sale_price: end_property_value, upfront: future_sale_upfront)
  end

  def future_sale_net_proceeds
    costs = future_exit_costs
    return if costs.nil?

    future_sale_upfront - costs
  end

  def hold
    cash_out = remaining_due_in_horizon + ownership_costs
    {
      key: "hold",
      cash_in: BigDecimal("0"),
      cash_out: cash_out,
      end_value: future_sale_net_proceeds,
      exit_costs: future_exit_costs,
      cash_flows: hold_cash_flows
    }
  end

  def rent
    setup = finishing_cost + furnishing_cost
    cash_in = Property::MoneyRounding.round(yearly_net_rent * horizon_years, currency)
    cash_out = setup + remaining_due_in_horizon + ownership_costs
    {
      key: "rent",
      cash_in: cash_in,
      cash_out: cash_out,
      end_value: future_sale_net_proceeds,
      exit_costs: future_exit_costs,
      cash_flows: rent_cash_flows(setup, cash_in)
    }
  end

  def scenarios
    [ sell, hold, rent ]
  end

  def cash_alternatives
    proceeds = resale.net_proceeds
    [
      cash_alternative("egp", egp_cash_rate, proceeds),
      cash_alternative("gold", gold_rate, proceeds),
      cash_alternative("usd", usd_rate, proceeds)
    ]
  end

  def snapshot
    {
      horizon_years: horizon_years,
      appreciation_percent: appreciation_percent,
      appreciation_source: appreciation_source,
      remaining_due_in_horizon: remaining_due_in_horizon,
      remaining_after_horizon: remaining_after_horizon,
      ownership_costs: ownership_costs,
      yearly_ownership_cost: yearly_ownership_cost,
      sell: sell,
      hold: hold,
      rent: rent,
      cash_alternatives: cash_alternatives,
      net_proceeds: resale.net_proceeds
    }
  end

  private
    def currency
      property.account.currency
    end

    def resale_inputs
      inputs.slice(
        :price_basis, :price_amount, :target_total_price, :overprice,
        :previous_price_basis, :previous_price_amount,
        :transfer_fee_kind, :transfer_fee_value, :broker_kind, :broker_value,
        :tax_kind, :tax_value, :tax_base,
        :scenario_price_basis, :scenario_price_amount
      ).tap do |values|
        if values[:scenario_price_amount].present?
          values[:price_basis] = values[:scenario_price_basis].presence || values[:price_basis]
          values[:price_amount] = values[:scenario_price_amount]
        elsif values[:price_amount].blank? && values[:target_total_price].blank? && values[:overprice].blank?
          start = property.market_comps.starting_price || current_value
          values[:price_basis] = "target_total_price"
          values[:price_amount] = start if start.to_d.positive?
        end
      end
    end

    def suggested_monthly_rent
      contract = property.active_rent_contract(as_of: as_of)
      return if contract.nil?

      Property::MoneyRounding.round(contract.annual_rent / 12, currency)
    end

    def valuation_history_appreciation
      first = property.account.entries.valuations.order(:date).first
      current = property.account.balance.to_d
      return if first.nil? || current <= 0 || first.amount.to_d <= 0

      years = year_span(first.date, as_of)
      return if years < 0.25

      annualized_percent(first.amount.to_d, current, years)
    end

    def comps_appreciation
      suggested = property.market_comps.starting_price
      base = property.buying_price_amount
      start_on = property.buying_date
      return if suggested.nil? || base.zero? || start_on.nil?

      years = year_span(start_on, as_of)
      return if years < 0.25 || suggested.to_d <= 0

      annualized_percent(base, suggested.to_d, years)
    end

    def year_span(from, to)
      ((to - from).to_d / BigDecimal("365.25"))
    end

    def annualized_percent(start_amount, end_amount, years)
      ratio = end_amount / start_amount
      growth = (ratio**(1 / years)) - 1
      (growth * 100).round(2)
    end

    def grow(amount, yearly_percent, years)
      return if amount.nil?

      factor = (1 + (yearly_percent.to_d / 100))**years
      Property::MoneyRounding.round(amount.to_d * factor, currency)
    end

    def outstanding_installments
      @outstanding_installments ||= property.installments.outstanding.to_a
    end

    def sell_cash_flows(proceeds)
      return [] if proceeds.nil?

      [ { label: "net_proceeds", amount: proceeds, direction: "in", on: as_of } ]
    end

    def hold_cash_flows
      installment_flows + ownership_flows
    end

    def rent_cash_flows(setup, cash_in)
      flows = []
      flows << { label: "finishing", amount: finishing_cost, direction: "out", on: as_of } if finishing_cost.positive?
      flows << { label: "furnishing", amount: furnishing_cost, direction: "out", on: as_of } if furnishing_cost.positive?
      flows.concat(installment_flows)
      flows.concat(ownership_flows)
      flows << { label: "net_rent", amount: cash_in, direction: "in", on: horizon_end } if cash_in.positive?
      flows
    end

    def installment_flows
      outstanding_installments.filter_map do |installment|
        next if installment.due_date > horizon_end

        { label: "installment", amount: installment.remaining_amount, direction: "out", on: [ installment.due_date, as_of ].max }
      end
    end

    def ownership_flows
      return [] if ownership_costs.zero?

      [ { label: "ownership_costs", amount: ownership_costs, direction: "out", on: horizon_end } ]
    end

    def cash_alternative(key, rate, proceeds)
      {
        key: key,
        rate: rate,
        end_value: proceeds && rate ? grow(proceeds, rate, horizon_years) : (key == "egp" && proceeds ? grow(proceeds, BigDecimal("0"), horizon_years) : nil)
      }
    end

    def decimal(key)
      value = inputs[key]
      return if value.blank?

      value.to_d
    end
end
