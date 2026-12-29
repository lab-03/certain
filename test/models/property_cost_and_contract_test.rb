require "test_helper"

class PropertyCostAndContractTest < ActiveSupport::TestCase
  setup do
    @account = accounts(:property)
    @property = @account.property
    @property.remember_purchase!(price: 1_000_000, date: Date.new(2025, 1, 1))
  end

  test "cost of ownership adds extra charges to the unit price" do
    @property.installments.create!(kind: "installment", due_date: Date.new(2026, 1, 1), amount: 1_000_000, paid_amount: 400_000)
    @property.installments.create!(kind: "maintenance_deposit", due_date: Date.new(2026, 6, 1), amount: 80_000, paid_amount: 20_000)
    @property.installments.create!(kind: "club_membership", due_date: Date.new(2026, 7, 1), amount: 50_000)

    cost = @property.cost_of_ownership
    assert_equal BigDecimal("1000000"), cost.unit_price
    assert_equal BigDecimal("130000"), cost.extra_charges
    assert_equal BigDecimal("1130000"), cost.total_cost
    assert_equal BigDecimal("420000"), cost.paid_amount
    assert_equal BigDecimal("710000"), cost.remaining_amount
    assert_equal BigDecimal("37.17"), cost.paid_percent
  end

  test "creating a maintenance charge reuses an existing maintenance deposit installment" do
    existing = @property.installments.create!(kind: "maintenance_deposit", due_date: Date.new(2026, 3, 1), amount: 75_000, label: "Maintenance")

    charge = @property.developer_charges.create!(kind: "maintenance_deposit", amount: 75_000, due_date: Date.new(2026, 4, 1))
    charge.adopt_existing_or_generate!

    assert_equal 1, @property.installments.where(kind: "maintenance_deposit").count
    assert_equal existing.id, charge.installments.first.id
    assert_equal BigDecimal("75000"), charge.reload.amount
    assert_equal BigDecimal("75000"), charge.schedule_amount
  end

  test "a maintenance charge with a different amount does not replace the typed amount" do
    @property.installments.create!(kind: "maintenance_deposit", due_date: Date.new(2026, 3, 1), amount: 75_000, label: "Maintenance")

    charge = @property.developer_charges.create!(kind: "maintenance_deposit", amount: 10_000, due_date: Date.new(2026, 4, 1))
    charge.adopt_existing_or_generate!

    assert_equal BigDecimal("10000"), charge.reload.amount
    assert_equal BigDecimal("10000"), charge.schedule_amount
    assert_equal 2, @property.installments.where(kind: "maintenance_deposit").count
  end

  test "an other charge does not adopt unrelated one-off installments" do
    existing = @property.installments.create!(kind: "one_off", due_date: Date.new(2026, 3, 1), amount: 5_000, label: "Legal fees")

    charge = @property.developer_charges.create!(kind: "other", amount: 2_000, due_date: Date.new(2026, 4, 1), label: "Admin fee")
    charge.adopt_existing_or_generate!

    assert_nil existing.reload.property_developer_charge_id
    assert_equal BigDecimal("2000"), charge.reload.amount
    assert_equal BigDecimal("2000"), charge.schedule_amount
    assert_equal 1, charge.installments.count
    assert_equal BigDecimal("7000"), @property.cost_of_ownership.extra_charges
  end

  test "editing or deleting a charge installment keeps the charge total in sync" do
    charge = @property.developer_charges.create!(
      kind: "club_membership",
      amount: 40_000,
      installment_count: 2,
      start_date: Date.new(2026, 3, 1),
      frequency: "quarterly"
    )
    charge.generate_schedule!
    first, second = charge.installments.chronological.to_a

    first.update!(amount: 25_000)
    assert_equal BigDecimal("45000"), charge.reload.amount
    assert_equal BigDecimal("45000"), charge.schedule_amount
    assert_equal BigDecimal("45000"), @property.cost_of_ownership.extra_charges

    second.destroy!
    assert_equal BigDecimal("25000"), charge.reload.amount
    assert_equal 1, charge.schedule_count
    assert_equal BigDecimal("25000"), charge.schedule_amount
  end

  test "a scheduled club charge creates installment rows that flow into remaining and forecast" do
    charge = @property.developer_charges.create!(
      kind: "club_membership",
      amount: 40_000,
      installment_count: 4,
      start_date: Date.current.next_month.beginning_of_month,
      frequency: "quarterly"
    )
    charge.generate_schedule!

    assert_equal 4, charge.installments.count
    assert_equal BigDecimal("40000"), charge.installments.sum(:amount)
    assert_equal BigDecimal("40000"), @property.remaining_installments_amount
    assert_equal charge.installments.chronological.first, @property.next_installment

    forecast = @property.forecast(as_of: Date.current, months: 12, bucket: "month")
    forecast_total = forecast.periods.sum(BigDecimal("0")) { |period| period[:installments] }
    assert_equal BigDecimal("40000"), forecast_total
  end

  test "overdue extra charges appear in overdue installments and portfolio remaining" do
    charge = @property.developer_charges.create!(kind: "garage", amount: 25_000, due_date: 10.days.ago.to_date, grace_period_days: 0)
    charge.generate_schedule!

    assert @property.overdue_installments.any?
    portfolio = Property::Portfolio.new(user: users(:family_admin))
    remaining = portfolio.totals_by_currency[@account.currency][:remaining_installments]
    assert_equal BigDecimal("25000"), remaining
    assert portfolio.overdue_installments.any? { |row| row.kind == "garage" }
  end

  test "delivery tracker reports lateness and caps estimated compensation" do
    @property.update!(delivery_date: Date.new(2026, 1, 1))
    @property.create_purchase_contract!(
      contractual_delivery_date: Date.new(2026, 1, 1),
      delivery_grace_period_days: 30,
      delay_compensation_kind: "percent_of_unit_price_per_month",
      delay_compensation_value: 1,
      delay_compensation_cap: 15_000,
      late_payment_penalty_terms: "2% per month on overdue installments",
      assignment_min_paid_percent: 40,
      assignment_requires_developer_approval: true
    )
    @property.installments.create!(kind: "installment", due_date: Date.new(2026, 1, 1), amount: 1_000_000, paid_amount: 200_000)

    tracker = @property.delivery_tracker(as_of: Date.new(2026, 4, 15))
    assert tracker.late?
    assert_equal 74, tracker.days_late
    assert_equal 3, tracker.months_late
    assert_equal BigDecimal("15000"), tracker.estimated_compensation
    refute tracker.assignment_eligible?
    assert_includes tracker.assignment_blockers, :min_paid_percent
    assert_includes tracker.assignment_blockers, :developer_approval
    assert_equal "2% per month on overdue installments", tracker.contract.late_payment_penalty_terms
  end

  test "handover on time is not late and assignment uses paid percent" do
    @property.installments.create!(kind: "installment", due_date: Date.new(2026, 1, 1), amount: 1_000_000, paid_amount: 500_000)
    @property.create_purchase_contract!(
      contractual_delivery_date: Date.new(2026, 6, 1),
      delivery_grace_period_days: 0,
      handover_date: Date.new(2026, 5, 20),
      assignment_min_paid_percent: 40,
      assignment_transfer_fee: 10_000,
      assignment_requires_developer_approval: true,
      assignment_developer_approved: true
    )

    tracker = @property.delivery_tracker(as_of: Date.new(2026, 7, 1))
    refute tracker.late?
    assert_equal 0, tracker.days_late
    assert_equal BigDecimal("0"), tracker.estimated_compensation
    assert tracker.assignment_eligible?
    snapshot = tracker.assignment_terms
    assert_equal BigDecimal("10000"), snapshot[:transfer_fee]
    assert_equal BigDecimal("500000"), snapshot[:paid_amount]
    assert_equal BigDecimal("500000"), snapshot[:remaining_amount]
  end

  test "recording a charge payment does not change net worth or create ledger entries" do
    balance_before = @account.balance
    entries_before = @account.entries.count
    charge = @property.developer_charges.create!(kind: "utility_meters", amount: 12_000, due_date: Date.current)
    charge.generate_schedule!
    charge.installments.first.record_payment!(amount: 12_000, paid_on: Date.current)

    assert_equal balance_before, @account.reload.balance
    assert_equal entries_before, @account.entries.count
  end

  test "penalty terms are stored and do not change remaining amounts" do
    installment = @property.installments.create!(kind: "installment", due_date: 40.days.ago.to_date, amount: 10_000)
    @property.create_purchase_contract!(late_payment_penalty_terms: "Interest of 1.5% per month")

    assert_equal BigDecimal("10000"), installment.remaining_amount
    assert_equal BigDecimal("10000"), @property.remaining_installments_amount
  end
end
