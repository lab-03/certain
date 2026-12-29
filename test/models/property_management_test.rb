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

  test "regenerating a plan keeps recorded payments" do
    plan = @property.create_installment_plan!(
      total_amount: 100_000,
      down_payment: 20_000,
      frequency: "annual",
      installment_count: 4,
      start_date: Date.new(2026, 1, 31)
    )
    plan.generate_schedule!
    installment = @property.installments.generated.find_by(kind: "installment")
    installment.record_payment!(amount: installment.amount, paid_on: Date.current)

    plan.update!(installment_count: 3)
    plan.generate_schedule!

    installment.reload
    assert_equal 1, installment.payments.count
    assert_equal installment.payments.sum(:amount), installment.paid_amount
    assert PropertyInstallment.exists?(installment.id)
  end

  test "monthly rent dates stay anchored to a month-end start" do
    contract = @property.rent_contracts.create!(
      tenant_name: "Nour Ali",
      start_date: Date.new(2026, 1, 31),
      end_date: Date.new(2026, 6, 30),
      rent_amount: 10_000,
      payment_frequency: "monthly",
      annual_increase_percent: 0,
      status: "active"
    )
    contract.generate_schedule!

    assert_equal(
      [ Date.new(2026, 1, 31), Date.new(2026, 2, 28), Date.new(2026, 3, 31), Date.new(2026, 4, 30), Date.new(2026, 5, 31), Date.new(2026, 6, 30) ],
      contract.dues.chronological.map(&:due_date)
    )
  end

  test "editing a contract after a receipt keeps the paid due" do
    contract = @property.rent_contracts.create!(
      tenant_name: "Nour Ali",
      start_date: Date.new(2026, 1, 15),
      end_date: Date.new(2026, 4, 15),
      rent_amount: 1000,
      payment_frequency: "monthly",
      status: "active"
    )
    contract.generate_schedule!
    paid = contract.dues.chronological.first
    paid.record_receipt!(amount: paid.amount, received_on: paid.due_date)

    contract.start_date = Date.new(2026, 2, 1)
    contract.rent_amount = 2000
    assert contract.receipted_period_conflict?
    assert_raises(ArgumentError) { contract.generate_schedule! }

    assert PropertyRentDue.exists?(paid.id)
    assert paid.reload.paid?
    assert_equal Date.new(2026, 1, 15), paid.due_date
  end

  test "shrinking a plan is rejected when a paid installment falls outside it" do
    plan = @property.create_installment_plan!(
      total_amount: 100_000,
      down_payment: 0,
      frequency: "annual",
      installment_count: 4,
      start_date: Date.new(2026, 1, 31)
    )
    plan.generate_schedule!
    last = @property.installments.generated.chronological.last
    last.record_payment!(amount: last.amount, paid_on: last.due_date)

    plan.installment_count = 2
    assert_raises(ArgumentError) { plan.generate_schedule! }
    assert PropertyInstallment.exists?(last.id)
    assert_equal 1, last.payments.count
  end

  test "forecast uses twelve calendar months and keeps arrears separate" do
    @property.installments.create!(kind: "installment", due_date: Date.current - 10, amount: 4_000)
    @property.installments.create!(kind: "installment", due_date: Date.current + 10, amount: 2_000)
    forecast = @property.forecast(as_of: Date.current, months: 12, bucket: "month")

    assert_equal 12, forecast.periods.size
    assert_equal forecast.periods.sum { |period| period[:net] }, forecast.totals[:net]
    assert_equal BigDecimal("4000"), forecast.arrears[:installments]
    assert forecast.periods.none? { |period| period[:installments] == BigDecimal("4000") }
  end

  test "rejects an unbounded installment count and rent span" do
    plan = @property.build_installment_plan(
      total_amount: 100_000,
      down_payment: 0,
      frequency: "monthly",
      installment_count: 100_000,
      start_date: Date.current
    )
    assert_not plan.valid?

    contract = @property.rent_contracts.build(
      tenant_name: "Nour Ali",
      start_date: Date.new(2000, 1, 1),
      end_date: Date.new(2100, 1, 1),
      rent_amount: 1000,
      payment_frequency: "monthly",
      status: "active"
    )
    assert_not contract.valid?
  end

  test "balloon extras stay interest-free and inside the plan total" do
    plan = @property.create_installment_plan!(
      total_amount: 120_000,
      down_payment: 20_000,
      frequency: "quarterly",
      installment_count: 4,
      start_date: Date.new(2026, 1, 1),
      extra_amount: 10_000,
      extra_frequency: "annual",
      extra_count: 2,
      grace_period_days: 5,
      payee: "Palm Hills"
    )
    plan.generate_schedule!

    balloons = @property.installments.where(kind: "balloon")
    assert_equal 2, balloons.count
    assert_equal BigDecimal("20000"), balloons.sum(:amount)
    assert_equal BigDecimal("120000"), @property.installments.generated.sum(:amount)
    assert_equal 5, balloons.first.grace_period_days
    assert_equal "Palm Hills", balloons.first.payee
  end

  test "grace period delays overdue status" do
    installment = @property.installments.create!(kind: "one_off", due_date: Date.new(2026, 6, 1), amount: 1000, grace_period_days: 5)
    assert installment.in_grace?(as_of: Date.new(2026, 6, 4))
    assert_not installment.overdue?(as_of: Date.new(2026, 6, 4))
    assert installment.overdue?(as_of: Date.new(2026, 6, 7))
  end

  test "one-off raise updates unpaid future dues and leaves receipts alone" do
    contract = @property.rent_contracts.create!(
      tenant_name: "Nour Ali",
      start_date: Date.new(2026, 1, 1),
      end_date: Date.new(2026, 6, 30),
      rent_amount: 10_000,
      payment_frequency: "monthly",
      annual_increase_percent: 0,
      status: "active"
    )
    contract.generate_schedule!
    paid = contract.dues.chronological.first
    paid.record_receipt!(amount: paid.amount, received_on: paid.due_date, payment_method: "cheque", reference_number: "CH-1")

    contract.apply_one_off_raise!(effective_on: Date.new(2026, 3, 1), kind: "percent", value: 10)

    assert_equal BigDecimal("10000"), paid.reload.amount
    assert_equal BigDecimal("10000"), paid.received_amount
    later = contract.dues.find_by!(due_date: Date.new(2026, 3, 1))
    assert_equal BigDecimal("11000"), later.amount
    assert_equal 1, contract.rent_raises.count
  end

  test "renewing a contract keeps the old schedule and starts a new one" do
    contract = @property.rent_contracts.create!(
      tenant_name: "Nour Ali",
      start_date: Date.new(2026, 1, 1),
      end_date: Date.new(2026, 12, 31),
      rent_amount: 10_000,
      payment_frequency: "annual",
      status: "active"
    )
    contract.generate_schedule!
    successor = contract.renew!(start_date: Date.new(2027, 1, 1), end_date: Date.new(2027, 12, 31), rent_amount: 12_000)

    assert_equal "active", contract.reload.status
    assert_equal contract.id, successor.renewed_from_id
    assert_equal BigDecimal("12000"), successor.dues.first.amount
    assert_equal 1, contract.dues.count
  end

  test "forecast uses raises and does not create records" do
    contract = @property.rent_contracts.create!(
      tenant_name: "Nour Ali",
      start_date: Date.current.beginning_of_month,
      end_date: 11.months.from_now.to_date,
      rent_amount: 10_000,
      payment_frequency: "monthly",
      annual_increase_percent: 10,
      status: "active"
    )
    contract.generate_schedule!
    @property.installments.create!(kind: "installment", due_date: 1.month.from_now.to_date, amount: 5_000)

    assert_no_difference [ "PropertyRentDue.count", "PropertyInstallment.count", "PropertyExpense.count" ] do
      forecast = @property.forecast(months: 12, bucket: "month", continue_rent: false)
      assert forecast.periods.any?
      assert forecast.assumptions.any?
      assert forecast.totals[:rent].positive?
    end
  end

  test "analytics report collection rate and appreciation" do
    @property.update!(purchase_price: 100_000, occupancy_status: "rented")
    @account.update!(balance: 120_000)
    @property.reload
    contract = @property.rent_contracts.create!(
      tenant_name: "Nour Ali",
      start_date: 2.months.ago.to_date,
      end_date: 10.months.from_now.to_date,
      rent_amount: 1_000,
      payment_frequency: "monthly",
      status: "active"
    )
    contract.generate_schedule!
    due = contract.dues.chronological.first
    due.record_receipt!(amount: due.amount, received_on: due.due_date)

    analytics = @property.analytics
    assert analytics.collection_rate.positive?
    expected = (((@account.reload.balance.to_d - 100_000) / 100_000) * 100).round(1)
    assert_equal expected, analytics.appreciation_percent
    assert_equal "rented", analytics.occupancy
  end

  test "ended contract unpaid rent stays in overdue totals and arrears" do
    contract = @property.rent_contracts.create!(
      tenant_name: "Nour Ali",
      start_date: Date.current - 2.months,
      end_date: Date.current - 1.day,
      rent_amount: 10_000,
      payment_frequency: "monthly",
      status: "active"
    )
    contract.generate_schedule!
    contract.update!(status: "ended")

    assert @property.overdue_rent_amount.positive?
    assert_equal @property.overdue_rent_amount, @property.forecast.arrears[:rent]
  end

  test "renewal before the current contract ends keeps remaining dues collectible" do
    contract = @property.rent_contracts.create!(
      tenant_name: "Nour Ali",
      start_date: Date.current.beginning_of_month,
      end_date: 2.months.from_now.to_date,
      rent_amount: 10_000,
      payment_frequency: "monthly",
      status: "active"
    )
    contract.generate_schedule!
    successor = contract.renew!(start_date: contract.end_date + 1.day, end_date: contract.end_date + 1.year, rent_amount: 12_000)

    assert_equal "active", contract.reload.status
    remaining = contract.dues.outstanding.chronological.first
    assert remaining
    assert_equal remaining, @property.next_rent_due
    remaining.record_receipt!(amount: remaining.remaining_amount, received_on: Date.current)
    assert remaining.reload.paid?
    assert successor.dues.any?
    forecast = @property.forecast(months: 12, bucket: "month")
    assert forecast.periods.sum { |period| period[:rent] }.positive?
  end

  test "monthly and yearly forecasts cover the same period and totals" do
    contract = @property.rent_contracts.create!(
      tenant_name: "Nour Ali",
      start_date: Date.current.beginning_of_month,
      end_date: 18.months.from_now.to_date,
      rent_amount: 10_000,
      payment_frequency: "monthly",
      status: "active"
    )
    contract.generate_schedule!
    monthly = @property.forecast(months: 12, bucket: "month")
    yearly = @property.forecast(months: 12, bucket: "year")

    assert_equal 12, monthly.periods.size
    assert_equal monthly.totals, yearly.totals
    assert_operator yearly.periods.size, :>=, 1
  end

  test "duplicate and out-of-range one-off raises are rejected and a raise can be removed" do
    contract = @property.rent_contracts.create!(
      tenant_name: "Nour Ali",
      start_date: Date.new(2026, 1, 1),
      end_date: Date.new(2026, 12, 31),
      rent_amount: 10_000,
      payment_frequency: "monthly",
      annual_increase_percent: 0,
      status: "active"
    )
    contract.generate_schedule!
    contract.apply_one_off_raise!(effective_on: Date.new(2026, 3, 1), kind: "percent", value: 5)
    assert_raises(ArgumentError) { contract.apply_one_off_raise!(effective_on: Date.new(2026, 3, 1), kind: "percent", value: 5) }
    assert_raises(ArgumentError) { contract.apply_one_off_raise!(effective_on: Date.new(2027, 1, 1), kind: "percent", value: 5) }
    assert_includes contract.pricing.history.map { |event| event[:effective_on] }, Date.new(2026, 3, 1)

    march = contract.dues.find_by!(due_date: Date.new(2026, 3, 1))
    assert_equal BigDecimal("10500"), march.amount
    contract.remove_one_off_raise!(contract.rent_raises.one_off.first)
    assert_equal BigDecimal("10000"), march.reload.amount
  end

  test "a contract can be renewed only once and yield follows the contract in effect today" do
    @account.update!(balance: 1_000_000)
    contract = @property.rent_contracts.create!(
      tenant_name: "Nour Ali",
      start_date: Date.current.beginning_of_month,
      end_date: 2.months.from_now.to_date,
      rent_amount: 10_000,
      payment_frequency: "monthly",
      status: "active"
    )
    contract.generate_schedule!
    contract.renew!(start_date: contract.end_date + 1.day, end_date: contract.end_date + 1.year, rent_amount: 20_000)

    assert_raises(ArgumentError) { contract.renew!(start_date: contract.end_date + 1.day, end_date: contract.end_date + 1.year, rent_amount: 20_000) }
    assert_equal contract, @property.active_rent_contract
    assert_equal BigDecimal("12.0"), @property.rental_yield
    assert_equal "rented", @property.current_occupancy

    travel_to contract.end_date + 1.day do
      assert_equal BigDecimal("20000"), @property.active_rent_contract.rent_amount
      assert_equal BigDecimal("24.0"), @property.rental_yield
    end
  end

  test "continuation applies only after the last contract and not after a manual end" do
    contract = @property.rent_contracts.create!(
      tenant_name: "Nour Ali",
      start_date: Date.current.beginning_of_month,
      end_date: 1.month.from_now.to_date,
      rent_amount: 10_000,
      payment_frequency: "monthly",
      status: "active"
    )
    contract.generate_schedule!
    successor = contract.renew!(start_date: contract.end_date + 1.day, end_date: 3.months.from_now.to_date, rent_amount: 20_000)
    continued = @property.forecast(months: 12, bucket: "month", continue_rent: true)
    plain = @property.forecast(months: 12, bucket: "month", continue_rent: false)
    assert continued.totals[:rent] >= plain.totals[:rent]

    successor.end_early!(termination_date: successor.start_date)
    stopped = @property.forecast(months: 12, bucket: "month", continue_rent: true)
    without_continuation = @property.forecast(months: 12, bucket: "month", continue_rent: false)
    assert_equal without_continuation.totals[:rent], stopped.totals[:rent]
  end

  test "ending early keeps owed dues and drops later unpaid dues from arrears" do
    contract = @property.rent_contracts.create!(
      tenant_name: "Nour Ali",
      start_date: Date.current.beginning_of_month,
      end_date: 6.months.from_now.to_date,
      rent_amount: 8_000,
      payment_frequency: "monthly",
      status: "active"
    )
    contract.generate_schedule!
    later = contract.dues.chronological.last
    contract.end_early!(termination_date: Date.current)
    assert_raises(ArgumentError) { contract.end_early!(termination_date: Date.current) }

    assert contract.counts_due?(contract.dues.chronological.first)
    assert_not contract.counts_due?(later)
    assert_equal "cancelled", later.status
    travel_to later.due_date + 1.day do
      refute_includes @property.counting_rent_dues.outstanding.map(&:id), later.id
      assert @property.overdue_rent_amount(as_of: Date.current) < later.amount + contract.dues.where("due_date <= ?", contract.termination_date).sum(:amount)
    end
  end

  test "editing either contract in a renewal chain cannot overlap" do
    contract = @property.rent_contracts.create!(
      tenant_name: "Nour Ali",
      start_date: Date.new(2026, 1, 1),
      end_date: Date.new(2026, 6, 30),
      rent_amount: 10_000,
      payment_frequency: "monthly",
      status: "active"
    )
    successor = contract.renew!(start_date: Date.new(2026, 7, 1), end_date: Date.new(2026, 12, 31), rent_amount: 11_000)
    contract.end_date = Date.new(2026, 7, 15)
    assert contract.renewal_dates_overlap?
    successor.start_date = Date.new(2026, 6, 1)
    assert successor.renewal_dates_overlap?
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
