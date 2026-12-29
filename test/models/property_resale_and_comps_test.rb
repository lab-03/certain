require "test_helper"

class PropertyResaleAndCompsTest < ActiveSupport::TestCase
  setup do
    @account = accounts(:property)
    @property = @account.property
    @property.remember_purchase!(price: 1_000_000, date: Date.new(2025, 1, 1))
    @property.update!(area_value: 100, area_unit: "sqm")
    @property.installments.create!(kind: "installment", due_date: Date.new(2026, 1, 1), amount: 1_000_000, paid_amount: 400_000)
    @property.installments.create!(kind: "maintenance_deposit", due_date: Date.new(2026, 2, 1), amount: 80_000, paid_amount: 80_000)
    @property.create_purchase_contract!(assignment_transfer_fee: 20_000, assignment_min_paid_percent: 30)
  end

  test "target price and overprice derive each other and net proceeds" do
    resale = @property.resale_exit(
      target_total_price: 1_200_000,
      transfer_fee_kind: "fixed",
      transfer_fee_value: 20_000,
      broker_kind: "percent",
      broker_value: 2,
      tax_kind: "percent",
      tax_value: 2.5,
      tax_base: "total_price"
    )

    assert_equal BigDecimal("480000"), resale.paid_amount
    assert_equal BigDecimal("600000"), resale.remaining_amount
    assert_equal BigDecimal("80000"), resale.extra_charges_paid
    assert_equal BigDecimal("120000"), resale.overprice
    assert_equal BigDecimal("600000"), resale.upfront_cash
    assert_equal BigDecimal("24000"), resale.broker_commission
    assert_equal BigDecimal("30000"), resale.disposal_tax
    assert_equal BigDecimal("526000"), resale.net_proceeds
    assert_equal BigDecimal("46000"), resale.profit
    assert resale.eligible?

    from_overprice = @property.resale_exit(overprice: 120_000)
    assert_equal BigDecimal("1200000"), from_overprice.target_total_price
  end

  test "price basis ignores the unused price field when recalculating" do
    first = @property.resale_exit(price_basis: "target_total_price", price_amount: 1_200_000, target_total_price: 1_200_000, overprice: 120_000)
    second = @property.resale_exit(price_basis: "target_total_price", price_amount: 1_300_000, target_total_price: 1_200_000, overprice: 120_000)

    assert_equal BigDecimal("120000"), first.overprice
    assert_equal BigDecimal("220000"), second.overprice
    assert_equal BigDecimal("700000"), second.upfront_cash
  end

  test "tax base can use the upfront amount and fully paid units have no takeover" do
    @property.installments.find_each { |installment| installment.update!(paid_amount: installment.amount) }
    resale = @property.resale_exit(overprice: 50_000, tax_kind: "percent", tax_value: 2.5, tax_base: "upfront", broker_value: 0, transfer_fee_value: 0)

    assert resale.fully_paid?
    assert_equal BigDecimal("0"), resale.remaining_amount
    assert_equal BigDecimal("1130000"), resale.upfront_cash
    assert_equal BigDecimal("28250"), resale.disposal_tax
  end

  test "ineligible transfer is reported without writing entries" do
    @property.purchase_contract.update!(assignment_min_paid_percent: 90, assignment_requires_developer_approval: true)
    entries_before = @account.entries.count
    balance_before = @account.balance
    resale = @property.resale_exit(overprice: 10_000)

    refute resale.eligible?
    assert_includes resale.blockers, :min_paid_percent
    assert_includes resale.blockers, :developer_approval
    assert_equal entries_before, @account.entries.count
    assert_equal balance_before, @account.reload.balance
  end

  test "comps derive price per sqm and keep cash and installment suggestions separate" do
    @property.comparables.create!(price: 1_100_000, area_sqm: 100, pricing_kind: "cash", listed_on: Date.current)
    @property.comparables.create!(price: 1_300_000, area_sqm: 100, pricing_kind: "cash", listed_on: Date.current)
    @property.comparables.create!(price: 1_500_000, area_sqm: 100, pricing_kind: "installment", upfront_amount: 400_000, remaining_term_months: 36, listed_on: Date.current)
    excluded = @property.comparables.create!(price: 9_000_000, area_sqm: 100, pricing_kind: "cash", listed_on: Date.current, excluded: true)

    comps = @property.market_comps
    assert_equal BigDecimal("12000"), comps.suggested_cash_price_per_sqm
    assert_equal BigDecimal("1200000"), comps.suggested_cash_value
    assert_equal BigDecimal("15000"), comps.suggested_installment_price_per_sqm
    assert_equal BigDecimal("1500000"), comps.suggested_installment_value
    assert_equal BigDecimal("1200000"), comps.starting_price
    assert excluded.excluded?
  end

  test "source links must be http or https" do
    comp = @property.comparables.build(price: 1_000_000, area_sqm: 90, pricing_kind: "cash", listed_on: Date.current, source_url: "javascript:alert(1)")
    refute comp.valid?
    assert_includes comp.errors[:source_url], "is invalid"

    comp.source_url = "https://example.com/listing"
    assert comp.valid?
  end
end
