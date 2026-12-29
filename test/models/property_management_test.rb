require "test_helper"

class PropertyManagementTest < ActiveSupport::TestCase
  setup do
    @account = accounts(:property)
    @property = @account.property
  end

  test "buying price stays put when the current value changes" do
    @property.remember_purchase!(price: 400_000, date: Date.new(2024, 1, 15))
    @account.set_current_balance(550_000)

    @property.reload
    assert_equal BigDecimal("400000"), @property.buying_price_amount
    assert_equal Date.new(2024, 1, 15), @property.buying_date
    assert_equal Money.new(150_000, @account.currency), @property.gain_loss
  end

  test "price per square meter converts square feet and handles missing area" do
    @property.update!(purchase_price: 1_076_390, area_value: 1000, area_unit: "sqft")
    @account.update!(balance: 1_076_390)

    expected_sqm = BigDecimal("1000") / BigDecimal(Property::SQFT_PER_SQM.to_s)
    assert_in_delta expected_sqm, @property.area_in_sqm, 0.0001
    assert_equal Property::MoneyRounding.round(@property.buying_price_amount / expected_sqm, @account.currency), @property.purchase_price_per_sqm

    @property.update!(area_value: 0)
    assert_nil @property.area_in_sqm
    assert_nil @property.purchase_price_per_sqm
    assert_nil @property.current_price_per_sqm
  end

  test "new properties default to square meters" do
    property = Property.new
    assert_equal "sqm", property.area_unit
  end

  test "installment schedule adds up exactly after rounding" do
    @account.update!(currency: "EGP")
    plan = @property.create_installment_plan!(
      total_amount: 1_000_000,
      down_payment: 100_000,
      frequency: "quarterly",
      installment_count: 7,
      start_date: Date.new(2026, 1, 1)
    )
    plan.generate_schedule!

    generated = @property.installments.generated
    assert_equal BigDecimal("1000000"), generated.sum(:amount)
    assert_equal 8, generated.count
    assert_equal Date.new(2026, 4, 1), generated.find_by(kind: "installment", position: 1).due_date
  end

  test "records a partial installment payment and reports remaining" do
    installment = @property.installments.create!(kind: "one_off", due_date: Date.current, amount: 10_000, label: "Maintenance")
    installment.record_payment!(amount: 2500, paid_on: Date.current)

    installment.reload
    assert_equal BigDecimal("2500"), installment.paid_amount
    assert_equal BigDecimal("7500"), installment.remaining_amount
    assert installment.partial?
    assert_equal BigDecimal("7500"), @property.remaining_installments_amount
  end

  test "rent schedule applies the annual increase on the anniversary" do
    contract = @property.rent_contracts.create!(
      tenant_name: "Nour Ali",
      tenant_phone: "01000000000",
      start_date: Date.new(2026, 1, 1),
      end_date: Date.new(2027, 12, 31),
      rent_amount: 10_000,
      payment_frequency: "annual",
      annual_increase_percent: 10,
      security_deposit: 20_000,
      status: "active"
    )
    contract.generate_schedule!

    dues = contract.dues.chronological
    assert_equal 2, dues.count
    assert_equal BigDecimal("10000"), dues.first.amount
    assert_equal BigDecimal("11000"), dues.second.amount
  end

  test "records a partial rent receipt" do
    contract = @property.rent_contracts.create!(
      tenant_name: "Nour Ali",
      start_date: Date.current,
      end_date: 1.year.from_now.to_date,
      rent_amount: 8000,
      payment_frequency: "monthly",
      status: "active"
    )
    contract.generate_schedule!
    due = contract.dues.chronological.first
    due.record_receipt!(amount: 3000, received_on: Date.current)

    due.reload
    assert_equal BigDecimal("3000"), due.received_amount
    assert_equal due.amount - 3000, due.remaining_amount
  end

  test "net rental income subtracts property expenses and ignores cost tags" do
    @property.expenses.create!(category: "maintenance", amount: 1500, incurred_on: Date.current)
    contract = @property.rent_contracts.create!(
      tenant_name: "Nour Ali",
      start_date: Date.current.beginning_of_month,
      end_date: 1.year.from_now.to_date,
      rent_amount: 8000,
      payment_frequency: "monthly",
      status: "active"
    )
    contract.generate_schedule!
    contract.dues.chronological.first.record_receipt!(amount: 8000, received_on: Date.current)

    assert_equal BigDecimal("6500"), @property.net_rental_income
  end

  test "portfolio totals stay grouped by currency and hide unshared properties" do
    other = families(:dylan_family).accounts.create!(
      name: "Cairo flat",
      accountable: Property.new(subtype: "apartment", area_value: 120, area_unit: "sqm", purchase_price: 2_000_000),
      balance: 2_200_000,
      currency: "EGP",
      owner: users(:family_admin)
    )
    other.accountable.installments.create!(kind: "installment", due_date: Date.current, amount: 50_000)

    portfolio = Property::Portfolio.new(user: users(:family_admin))
    assert_includes portfolio.accounts.map(&:id), @account.id
    assert_includes portfolio.accounts.map(&:id), other.id
    assert portfolio.totals_by_currency.key?("USD")
    assert portfolio.totals_by_currency.key?("EGP")
    refute_equal portfolio.totals_by_currency["USD"][:current_value], portfolio.totals_by_currency["EGP"][:current_value]

    member_portfolio = Property::Portfolio.new(user: users(:family_member))
    refute_includes member_portfolio.accounts.map(&:id), @account.id
    refute_includes member_portfolio.accounts.map(&:id), other.id
  end
end
