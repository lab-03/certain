require "test_helper"

class PropertyScenarioAndChequesTest < ActiveSupport::TestCase
  setup do
    @account = accounts(:property)
    @property = @account.property
    @property.remember_purchase!(price: 1_000_000, date: Date.new(2024, 1, 1))
    @account.update!(balance: 1_200_000)
    @installment = @property.installments.create!(kind: "installment", due_date: Date.current + 6.months, amount: 400_000, paid_amount: 100_000)
    @paid = @property.installments.create!(kind: "down_payment", due_date: Date.new(2024, 1, 1), amount: 200_000, paid_amount: 200_000)
    @property.expenses.create!(category: "fees", amount: 12_000, incurred_on: Date.current - 1.month)
    @property.create_purchase_contract!(assignment_transfer_fee: 10_000)
  end

  test "switching resale basis carries the matching derived amount" do
    first = @property.resale_exit(price_basis: "target_total_price", price_amount: 1_200_000, transfer_fee_value: 0, broker_value: 0, tax_value: 0)
    switched = @property.resale_exit(
      price_basis: "overprice",
      price_amount: 1_200_000,
      previous_price_basis: "target_total_price",
      previous_price_amount: 1_200_000,
      transfer_fee_value: 0,
      broker_value: 0,
      tax_value: 0
    )

    assert_equal first.overprice, switched.overprice
    assert_equal first.target_total_price, switched.target_total_price
    assert_equal first.net_proceeds, switched.net_proceeds

    back = @property.resale_exit(
      price_basis: "target_total_price",
      price_amount: switched.overprice,
      previous_price_basis: "overprice",
      previous_price_amount: switched.overprice,
      transfer_fee_value: 0,
      broker_value: 0,
      tax_value: 0
    )
    assert_equal BigDecimal("1200000"), back.target_total_price
  end

  test "hold rent and sell comparison uses resale proceeds and creates no entries" do
    entries_before = @account.entries.count
    comparison = @property.scenario_comparison(
      {
        scenario_horizon_years: 2,
        scenario_price_basis: "target_total_price",
        scenario_price_amount: 1_200_000,
        scenario_finishing_cost: 50_000,
        scenario_furnishing_cost: 20_000,
        scenario_monthly_rent: 10_000,
        scenario_vacancy_months: 1,
        scenario_management_cut: 10,
        scenario_appreciation_percent: 10,
        scenario_gold_rate: 8,
        scenario_usd_rate: 5,
        transfer_fee_kind: "fixed",
        transfer_fee_value: 10_000,
        broker_value: 0,
        tax_value: 0
      }
    )

    sell = comparison.sell
    hold = comparison.hold
    rent = comparison.rent

    assert_equal comparison.resale.net_proceeds, sell[:cash_in]
    assert_equal comparison.resale.net_proceeds, sell[:end_value]
    assert_equal BigDecimal("0"), sell[:cash_out]
    assert_equal comparison.remaining_due_in_horizon + comparison.ownership_costs, hold[:cash_out]
    assert_equal comparison.future_sale_net_proceeds, hold[:end_value]
    assert_equal comparison.future_exit_costs, hold[:exit_costs]
    assert_operator hold[:exit_costs], :>, 0
    assert_equal hold[:end_value], rent[:end_value]
    assert_equal BigDecimal("70000"), rent[:cash_out] - hold[:cash_out]
    assert rent[:cash_in].positive?
    assert_equal entries_before, @account.entries.count
    assert_equal BigDecimal("1200000"), @account.reload.balance

    gold = comparison.cash_alternatives.find { |row| row[:key] == "gold" }
    egp = comparison.cash_alternatives.find { |row| row[:key] == "egp" }
    assert_equal sell[:end_value], egp[:end_value]
    assert gold[:end_value] > sell[:end_value]
  end

  test "appreciation is prefilled from valuation history when present" do
    @account.entries.valuations.destroy_all
    @account.entries.create!(date: Date.new(2024, 1, 1), amount: 1_000_000, currency: @account.currency, entryable: Valuation.new, name: "Purchase")
    @account.entries.create!(date: Date.new(2026, 1, 1), amount: 1_210_000, currency: @account.currency, entryable: Valuation.new, name: "Update")

    @account.update!(balance: 1_210_000)
    @property.account.reload
    comparison = @property.scenario_comparison({}, as_of: Date.new(2026, 1, 1))
    assert_equal "valuation_history", comparison.appreciation_source
    assert_operator comparison.suggested_appreciation_percent, :>, 0
  end

  test "cheque reconciliation reports mismatches and contract risk" do
    cheque = @property.cheques.create!(
      property_installment: @paid,
      number: "1001",
      bank: "CIB",
      amount: 200_000,
      due_date: Date.current - 2.days,
      status: "issued"
    )
    bounced = @property.cheques.create!(
      property_installment: @installment,
      number: "1002",
      bank: "NBE",
      amount: 50_000,
      due_date: Date.current + 10.days,
      status: "issued"
    )
    bounced.transition_to!("bounced")
    cleared = @property.cheques.create!(
      number: "1003",
      bank: "QNB",
      amount: 25_000,
      due_date: Date.current,
      status: "issued"
    )
    cleared.transition_to!("cleared")
    unmatched = @property.developer_receipts.create!(number: "R-9", received_on: Date.current, amount: 10_000)
    statement = @property.developer_statements.create!(statement_on: Date.current, balance: 1)
    statement.lines.create!(occurred_on: Date.current, description: "Down payment", amount: 200_000, reference: "R-1")

    reconciliation = @property.cheque_reconciliation
    assert_includes reconciliation.paid_installments_without_receipt, @paid
    assert_includes reconciliation.cleared_cheques_without_receipt, cleared
    assert_includes reconciliation.receipts_without_installment, unmatched
    assert_includes reconciliation.bounced_unreplaced, bounced
    assert_includes reconciliation.overdue_cheques, cheque
    assert reconciliation.statement_balance_mismatch?
    assert reconciliation.statement_lines_mismatch?
    assert cheque.contract_risk?
    assert bounced.contract_risk?
    assert_equal 1, cheque.status_transitions.count
    assert_equal 2, bounced.status_transitions.count

    replacement = @property.cheques.create!(number: "1002-R", bank: "NBE", amount: 50_000, due_date: Date.current + 20.days)
    bounced.replace_with!(replacement)
    refute bounced.reload.bounced_unreplaced?
    assert_equal "replaced", bounced.status
    assert_equal replacement, bounced.replacement_cheque

    assert_raises(ArgumentError) { replacement.replace_with!(bounced) }
    assert_equal "issued", replacement.reload.status
    assert_nil replacement.replacement_cheque_id

    replacement.destroy!
    bounced.reload
    assert_equal "bounced", bounced.status
    assert_nil bounced.replacement_cheque_id
    assert bounced.bounced_unreplaced?
    assert_includes @property.cheque_reconciliation.risk_cheques, bounced
  end

  test "destroying a property still removes replacement-linked cheques" do
    original = @property.cheques.create!(number: "P-1", bank: "CIB", amount: 10_000, due_date: Date.current, status: "issued")
    original.transition_to!("bounced")
    replacement = @property.cheques.create!(number: "P-2", bank: "CIB", amount: 10_000, due_date: Date.current + 7.days)
    original.replace_with!(replacement)

    property_id = @property.id
    @account.destroy!
    refute Property.exists?(property_id)
    refute PropertyCheque.exists?(original.id)
    refute PropertyCheque.exists?(replacement.id)
  end

  test "cheque and receipt reject records from another property" do
    other = Account.create!(
      family: @account.family,
      owner: @account.owner,
      name: "Other unit",
      balance: 100_000,
      currency: @account.currency,
      accountable: Property.new
    )
    foreign = other.property.installments.create!(kind: "installment", due_date: Date.current, amount: 10_000)

    cheque = @property.cheques.build(number: "9", bank: "CIB", amount: 10, due_date: Date.current, property_installment: foreign)
    refute cheque.valid?

    receipt = @property.developer_receipts.build(number: "R-x", received_on: Date.current, amount: 10, property_installment: foreign)
    refute receipt.valid?
  end
end
