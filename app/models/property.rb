class Property < ApplicationRecord
  include Accountable

  SUBTYPES = {
    "single_family_home" => { short: "Single Family Home", long: "Single Family Home" },
    "multi_family_home" => { short: "Multi-Family Home", long: "Multi-Family Home" },
    "condominium" => { short: "Condo", long: "Condominium" },
    "townhouse" => { short: "Townhouse", long: "Townhouse" },
    "investment_property" => { short: "Investment Property", long: "Investment Property" },
    "second_home" => { short: "Second Home", long: "Second Home" },
    "apartment" => { short: "Apartment", long: "Apartment" },
    "villa" => { short: "Villa", long: "Villa" },
    "twin_house" => { short: "Twin House", long: "Twin House" },
    "duplex" => { short: "Duplex", long: "Duplex" },
    "chalet" => { short: "Chalet", long: "Chalet" },
    "office" => { short: "Office", long: "Office" },
    "shop" => { short: "Shop", long: "Shop" },
    "clinic" => { short: "Clinic", long: "Clinic" },
    "plot" => { short: "Plot", long: "Plot / Land" },
    "commercial" => { short: "Commercial", long: "Commercial Property" },
    "agri_land" => { short: "Agri Land", long: "Agricultural Land" }
  }.freeze

  FINISHING_STATUSES = %w[core_and_shell semi_finished fully_finished luxury].freeze
  FURNISHINGS = %w[unfurnished semi_furnished furnished].freeze
  OCCUPANCY_STATUSES = %w[owner_occupied rented vacant under_construction delivered].freeze

  has_one :address, as: :addressable, dependent: :destroy
  has_one :installment_plan, class_name: "PropertyInstallmentPlan", dependent: :destroy
  has_one :purchase_contract, class_name: "PropertyPurchaseContract", dependent: :destroy
  has_many :installments, class_name: "PropertyInstallment", dependent: :destroy
  has_many :developer_charges, class_name: "PropertyDeveloperCharge", dependent: :destroy
  has_many :comparables, class_name: "PropertyComparable", dependent: :destroy
  has_many :cheques, class_name: "PropertyCheque", dependent: :destroy
  has_many :developer_receipts, class_name: "PropertyDeveloperReceipt", dependent: :destroy
  has_many :developer_statements, class_name: "PropertyDeveloperStatement", dependent: :destroy
  has_many :rent_contracts, class_name: "PropertyRentContract", dependent: :destroy
  has_many :expenses, class_name: "PropertyExpense", dependent: :destroy
  has_many :property_attachments, as: :attachable, dependent: :destroy
  # Transactions with this tag count as the property's purchase costs. The
  # tag must be one of the family's own. A property not yet attached to a
  # saved account cannot reach the family, so Account checks it on create.
  belongs_to :cost_tag, class_name: "Tag", optional: true
  validate :cost_tag_in_family, if: -> { cost_tag_id.present? && will_save_change_to_cost_tag_id? }

  accepts_nested_attributes_for :address

  attribute :area_unit, :string, default: "sqm"

  validate :stored_purchase_price_positive
  validates :finishing_status, inclusion: { in: FINISHING_STATUSES }, allow_blank: true
  validates :furnishing, inclusion: { in: FURNISHINGS }, allow_blank: true
  validates :occupancy_status, inclusion: { in: OCCUPANCY_STATUSES }, allow_blank: true
  validates :ownership_share, numericality: { greater_than: 0, less_than_or_equal_to: 100 }, allow_nil: true
  validates :bedrooms, :parking_spaces, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true
  validates :bathrooms, :garden_area, :roof_area, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validate :map_url_is_http

  class << self
    def icon
      "home"
    end

    def color
      "#06AED4"
    end

    def classification
      "asset"
    end
  end

  SQFT_PER_SQM = 10.7639

  def area
    Measurement.new(area_value, area_unit) if area_value.present?
  end

  # Living area in whole square feet, the unit US valuation providers take;
  # nil when no usable (positive) area is stored.
  def area_in_sqft
    return nil unless area_value.to_i.positive?

    area_unit.to_s.strip.downcase == "sqm" ? (area_value * SQFT_PER_SQM).round : area_value
  end

  # Whether the user has set the living area, rather than it being the figure
  # an AVM provider returned when the property was created.
  def user_set_area?
    locked?(:area_value) || locked?(:area_unit)
  end

  # Stored buying price stays put when the current value changes. Existing
  # properties without a stored price keep using the opening valuation.
  def purchase_price
    buying_price_money
  end

  def buying_price_money
    currency = account&.currency
    if self[:purchase_price].present?
      return Money.new(self[:purchase_price], currency) if currency
      return self[:purchase_price]
    end
    return unless account

    first_valuation_amount
  end

  def buying_price_amount
    buying_price_money&.amount.to_d
  end

  def buying_date
    self[:purchase_date].presence || first_valuation_entry&.date
  end

  def area_in_sqm
    return nil unless area_value.to_d.positive?

    unit = area_unit.to_s.strip.downcase
    value = area_value.to_d
    case unit
    when "sqm" then value
    when "sqft" then value / BigDecimal(SQFT_PER_SQM.to_s)
    else
      nil
    end
  end

  def purchase_price_per_sqm
    price_per_sqm(buying_price_money)
  end

  def current_price_per_sqm
    price_per_sqm(account&.balance_money)
  end

  def gain_loss
    current = account&.balance_money
    purchase = buying_price_money
    return if current.nil? || purchase.nil?

    current - purchase
  end

  def remaining_installments_amount
    installments.sum(BigDecimal("0"), &:remaining_amount)
  end

  def remaining_installments_money
    Money.new(remaining_installments_amount, account.currency)
  end

  def equity_money
    account.balance_money - remaining_installments_money
  end

  def installment_progress
    total = installments.sum(BigDecimal("0")) { |installment| installment.amount.to_d }
    return if total.zero?

    paid = installments.sum(BigDecimal("0")) { |installment| installment.paid_amount.to_d }
    ((paid / total) * 100).round(1)
  end

  def next_installment(as_of: Date.current)
    installments.outstanding.chronological.first
  end

  def next_rent_due
    counting_rent_dues.outstanding.chronological.first
  end

  def installment_payoff_on
    installments.outstanding.maximum(:due_date)
  end

  def installments_left
    installments.outstanding.count
  end

  def filtered_installments(status, as_of: Date.current)
    rows = installments.includes(:payments, :property_attachments).chronological.to_a
    filter_schedule_rows(rows, status, as_of)
  end

  def filtered_rent_dues(contract, status, as_of: Date.current)
    rows = contract.dues.includes(:receipts).chronological.select { |due| contract.counts_due?(due) }
    filter_schedule_rows(rows, status, as_of)
  end

  def cost_of_ownership
    Property::CostOfOwnership.new(self)
  end

  def delivery_tracker(as_of: Date.current)
    Property::DeliveryTracker.new(self, as_of: as_of)
  end

  def market_comps
    Property::MarketComps.new(self)
  end

  def resale_exit(inputs = {})
    Property::ResaleExit.new(self, inputs)
  end

  def scenario_comparison(inputs = {}, as_of: Date.current)
    Property::ScenarioComparison.new(self, inputs, as_of: as_of)
  end

  def cheque_reconciliation(as_of: Date.current)
    Property::ChequeReconciliation.new(self, as_of: as_of)
  end

  def extra_charge_installments
    installments.where(kind: PropertyInstallment::EXTRA_CHARGE_KINDS)
  end

  def analytics(as_of: Date.current)
    Property::Analytics.new(self, as_of: as_of)
  end

  def forecast(as_of: Date.current, months: 12, bucket: "month", continue_rent: false)
    Property::Forecast.new(self, as_of: as_of, months: months, bucket: bucket, continue_rent: continue_rent)
  end

  def installment_schedule_groups(as_of: Date.current)
    schedule_groups(installments.includes(:payments).chronological, as_of: as_of)
  end

  def rent_due_schedule_groups(contract, as_of: Date.current)
    schedule_groups(contract.dues.includes(:receipts).chronological, as_of: as_of)
  end

  def overdue_installments(as_of: Date.current)
    installments.outstanding.where("due_date + grace_period_days < ?", as_of).chronological
  end

  def active_rent_contract(as_of: Date.current)
    rent_contracts.where.not(status: %w[draft cancelled])
                  .select { |contract| contract.in_effect?(as_of: as_of) }
                  .max_by(&:start_date)
  end

  def counting_rent_dues
    PropertyRentDue.joins(:property_rent_contract)
                   .where(property_rent_contracts: { property_id: id, status: %w[active ended] })
                   .where("property_rent_dues.received_amount > 0 OR property_rent_contracts.termination_date IS NULL OR property_rent_dues.due_date <= property_rent_contracts.termination_date")
  end

  def current_occupancy(as_of: Date.current)
    return "rented" if active_rent_contract(as_of: as_of)

    occupancy_status
  end

  def collected_rent_amount
    PropertyRentDue.joins(:property_rent_contract)
                   .where(property_rent_contracts: { property_id: id })
                   .sum(:received_amount)
                   .to_d
  end

  def overdue_rent_amount(as_of: Date.current)
    counting_rent_dues.outstanding
                      .where("property_rent_dues.due_date < ?", as_of)
                      .sum(Arel.sql("property_rent_dues.amount - property_rent_dues.received_amount"))
                      .to_d
  end

  def expense_total(from: nil, to: nil)
    scope = expenses
    scope = scope.in_period(from, to) if from && to
    scope.sum(:amount).to_d
  end

  # Operating result from recorded rent receipts minus recorded property
  # expenses. Cost-tag purchase transactions stay on the cost-basis cards
  # and are not subtracted again here.
  def net_rental_income(from: nil, to: nil)
    collected = if from && to
      PropertyRentReceipt.joins(property_rent_due: :property_rent_contract)
                         .where(property_rent_contracts: { property_id: id })
                         .where(received_on: from..to)
                         .sum(:amount)
                         .to_d
    else
      collected_rent_amount
    end
    collected - expense_total(from: from, to: to)
  end

  def rental_yield
    contract = active_rent_contract
    value = account&.balance.to_d
    return if contract.nil? || value.zero?

    ((contract.annual_rent / value) * 100).round(2)
  end

  def trend
    Trend.new(current: account.balance_money, previous: buying_price_money)
  end

  # Whether the given family owns this property's cost tag. An id that
  # matches no tag (deleted meanwhile, or made up) is not the family's.
  def cost_tag_in?(family)
    cost_tag_id.nil? || family.tags.exists?(id: cost_tag_id)
  end

  # Whether the overview should also show the trend in the family currency:
  # the property is valued in another currency and has a purchase value.
  def family_currency_trend_applicable?
    account.currency != account.family.currency && first_valuation_entry.present?
  end

  # The trend measured in the family currency, so a currency move that hides
  # or invents a gain shows up. The purchase value is converted at the rate on
  # its own date and the current value at today's rate.
  #
  # Only stored exchange rates are used (no provider call while rendering),
  # picked as ExchangeRate.find_stored_rate does: the latest on or before the
  # date, else the earliest after it. Never 1:1; nil when no rate is stored.
  def family_currency_trend
    return nil unless family_currency_trend_applicable?

    purchase = first_valuation_entry
    family_currency = account.family.currency
    previous_money = buying_price_money
    previous_date = buying_date || purchase.date
    previous = convert_with_stored_rate(previous_money, family_currency, previous_date)
    current = convert_with_stored_rate(account.balance_money, family_currency, Date.current)
    return nil if previous.nil? || current.nil?

    Trend.new(current: current, previous: previous)
  end

  def reload(*)
    remove_instance_variable(:@first_valuation_entry) if defined?(@first_valuation_entry)
    @purchase_costs = nil
    @stored_rates = nil
    super
  end

  # The transactions carrying the cost tag, in any of the family's accounts
  # that +user+ can see, closed ones included (the costs stay part of the
  # purchase). Excluded, pending, scheduled (future-dated) and split-parent
  # entries and transfers (Transaction::TRANSFER_KINDS, loan payments among
  # them) are left out, as in spending totals.
  def cost_entries_for(user)
    return Entry.none if cost_tag_id.nil?

    tagged = Tagging.where(tag_id: cost_tag_id, taggable_type: "Transaction").select(:taggable_id)

    account.family.entries
           .where(account_id: user.accessible_accounts.historical.select(:id))
           .where(entryable_type: "Transaction", entryable_id: Transaction.where(id: tagged).where.not(kind: Transaction::TRANSFER_KINDS).select(:id))
           .where(excluded: false)
           .excluding_pending
           .excluding_scheduled
           .excluding_split_parents
  end

  # The sum of the linked costs in the family currency: outflows add and
  # refunds subtract. Each transaction is converted into the family currency
  # at the stored rate on its own date (ExchangeRate.rate_sql), the pair
  # account syncs import for every currency in use. Nil when a cost's
  # currency has no stored rate at all. One query, run once per viewer,
  # currency and cost tag, as the overview reads it for several figures.
  def purchase_costs_for(user)
    currency = account.family.currency
    @purchase_costs ||= {}
    key = [ user.id, currency, cost_tag_id ]
    return @purchase_costs[key] if @purchase_costs.key?(key)

    rate = ExchangeRate.rate_sql(from: "entries.currency", to: ":currency", on: "entries.date")
    totals = Entry.sanitize_sql_array([
      "COALESCE(SUM(entries.amount * #{rate}), 0), COUNT(*) FILTER (WHERE (#{rate}) IS NULL)",
      { currency: currency }
    ])
    total, unconverted = cost_entries_for(user).pick(Arel.sql(totals)) || [ 0, 0 ]

    @purchase_costs[key] = unconverted.zero? ? Money.new(total, currency) : nil
  end

  # The purchase price, converted at the rate on its own date, plus the
  # linked costs, in the family currency; nil when a rate is missing.
  def cost_basis_for(user)
    currency = account.family.currency
    purchase = first_valuation_entry
    purchase_value = convert_with_stored_rate(buying_price_money, currency, buying_date || purchase&.date || Date.current)
    costs = purchase_costs_for(user)
    return nil if purchase_value.nil? || costs.nil?

    purchase_value + costs
  end

  # The current value, at today's rate, against the cost basis, in the
  # family currency; nil when a rate is missing.
  def cost_adjusted_trend_for(user)
    basis = cost_basis_for(user)
    current = convert_with_stored_rate(account.balance_money, account.family.currency, Date.current)
    Trend.new(current: current, previous: basis) if basis && current
  end

  def balance_display_name
    "market value"
  end

  def opening_balance_display_name
    "original purchase price"
  end

  # Balance updates are recorded as "Manual value update" reconciliations;
  # rename the one an AVM provider just wrote so the activity feed shows
  # where the value came from. Account::ReconciliationManager resets the name
  # on any later write to that day's entry.
  def name_avm_valuation!(date = Date.current)
    return if avm_provider.blank?

    entry = account.entries.valuations.find_by(date: date)
    return unless entry&.entryable&.reconciliation?

    provider_name = I18n.t("properties.avm_providers.#{avm_provider}", default: avm_provider.titleize)
    entry.update!(name: I18n.t("providers.property_valuation.entry_name", provider: provider_name))
  end

  # Whether an unlinked property can be linked to the given AVM provider for
  # automatic refreshes. Only address-based providers qualify: ID-based
  # providers (Chimnie) need an identifier that only the create-time lookup
  # supplies. The account must already be in the provider's currency so a
  # refresh can't write a valuation in the wrong currency. Unlike the
  # create-time lookup, which always sets the country, a manual address may
  # omit it, so require one to confirm the property is in the provider's
  # country.
  def avm_linkable?(provider_key)
    return false if avm_provider.present? || address&.country.blank?

    provider_class = Provider::PropertyValuationConcept.provider_class(provider_key)
    return false if provider_class.nil? || provider_class.requires_external_id?

    account.currency == provider_class.valuation_currency && provider_class.lookup_ready?(address)
  end

  # Configured providers this property can be linked to.
  def linkable_avm_providers
    return [] if avm_provider.present?

    registry = Provider::Registry.for_concept(:property_valuations)
    registry.provider_keys.select { |key| avm_linkable?(key) && registry.get_provider(key).present? }
  end

  # Links the property to an AVM provider and runs its first valuation right
  # away. The link is kept only if that valuation succeeds; a failure (an
  # address the provider can't value, an exhausted monthly budget) reverts
  # it, so the property can still be linked to another provider instead of
  # being stuck on one that never worked. Returns whether the link was kept.
  #
  # Claiming and reverting are conditional updates, so overlapping link
  # attempts can't clear each other's link: only the attempt that claimed the
  # unlinked property runs the valuation, and the revert only applies while
  # that attempt's link is still unsynced.
  def link_avm_provider!(provider_key)
    raise ArgumentError, "#{provider_key} can't be linked to this property" unless avm_linkable?(provider_key)

    key = provider_key.to_s
    claimed = Property.where(id: id, avm_provider: nil)
                      .update_all(avm_provider: key, avm_last_synced_on: nil, updated_at: Time.current)
    return false unless claimed == 1

    SyncPropertyValuationsJob.perform_now(property_id: id, force: true)
    reload
    return true if avm_provider == key && avm_last_synced_on.present?

    Property.where(id: id, avm_provider: key, avm_last_synced_on: nil)
            .update_all(avm_provider: nil, updated_at: Time.current)
    reload
    false
  end

  def remember_purchase!(price:, date:)
    update!(purchase_price: price, purchase_date: date)
  end

  def serializable_hash(options = nil)
    super.tap do |hash|
      hash["purchase_price"] = self[:purchase_price]&.to_s
    end
  end

  private
    def filter_schedule_rows(rows, status, as_of)
      case status.to_s
      when "overdue" then rows.select { |row| row.overdue?(as_of: as_of) }
      when "paid" then rows.select(&:paid?)
      when "upcoming" then rows.select { |row| !row.paid? && !row.overdue?(as_of: as_of) }
      else rows
      end
    end

    def schedule_groups(rows, as_of:)
      items = rows.to_a
      overdue = items.select { |row| row.overdue?(as_of: as_of) }
      upcoming = items.select { |row| !row.paid? && row.due_date >= as_of }.first(6)
      priority = (overdue + upcoming).uniq
      { priority: priority, rest: items - priority }
    end

    def stored_purchase_price_positive
      value = self[:purchase_price]
      return if value.nil?
      return if value.to_d.positive?

      errors.add(:purchase_price, :greater_than, count: 0)
    end

    def map_url_is_http
      return if map_url.blank?

      uri = URI.parse(map_url)
      return if uri.is_a?(URI::HTTP) && uri.host.present?

      errors.add(:map_url, :invalid)
    rescue URI::InvalidURIError
      errors.add(:map_url, :invalid)
    end

    def price_per_sqm(money)
      sqm = area_in_sqm
      return if money.nil? || sqm.nil? || sqm.zero?

      Property::MoneyRounding.round(money.amount.to_d / sqm, money.currency.iso_code)
    end

    def cost_tag_in_family
      family = account&.family
      return if family.nil? || cost_tag_in?(family)

      errors.add(:cost_tag, :other_family)
    end

    # Read up to three times per overview render (the card check, the trend
    # and its purchase value), so it is looked up once.
    def first_valuation_entry
      return @first_valuation_entry if defined?(@first_valuation_entry)

      @first_valuation_entry = account.entries.valuations.order(:date).first
    end

    def first_valuation_amount
      first_valuation_entry&.amount_money || account.balance_money
    end

    def convert_with_stored_rate(money, to_currency, date)
      return money if money.currency.iso_code == to_currency

      rate = stored_rate(money.currency.iso_code, to_currency, date)
      return nil unless rate

      money.exchange_to(to_currency, custom_rate: rate.rate)
    end

    def stored_rate(from, to, date)
      @stored_rates ||= {}
      key = [ from, to, date ]
      return @stored_rates[key] if @stored_rates.key?(key)

      @stored_rates[key] = ExchangeRate.find_stored_rate(from: from, to: to, date: date)
    end
end
