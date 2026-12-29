require "test_helper"

class Family::PropertyManagementExportTest < ActiveSupport::TestCase
  setup do
    @family = families(:dylan_family)
    @account = accounts(:property)
    @property = @account.property
    @property.update!(
      purchase_price: 400_000,
      purchase_date: Date.new(2024, 6, 1),
      compound_name: "Palm Hills",
      developer: "PHD",
      bedrooms: 3
    )
    plan = @property.create_installment_plan!(
      total_amount: 400_000,
      down_payment: 80_000,
      frequency: "annual",
      installment_count: 4,
      start_date: Date.new(2024, 6, 1)
    )
    plan.generate_schedule!
    @property.installments.generated.first.record_payment!(amount: 80_000, paid_on: Date.new(2024, 6, 1))
    contract = @property.rent_contracts.create!(
      tenant_name: "Export Tenant",
      start_date: Date.new(2025, 1, 1),
      end_date: Date.new(2025, 12, 31),
      rent_amount: 10_000,
      payment_frequency: "annual",
      status: "active"
    )
    contract.generate_schedule!
    contract.apply_one_off_raise!(effective_on: Date.new(2025, 6, 1), kind: "fixed", value: 500)
    contract.end_early!(termination_date: Date.new(2025, 6, 15))
    monthly = @property.rent_contracts.create!(
      tenant_name: "Monthly Tenant",
      start_date: Date.new(2025, 1, 1),
      end_date: Date.new(2025, 3, 31),
      rent_amount: 8_000,
      payment_frequency: "monthly",
      status: "active"
    )
    monthly.generate_schedule!
    monthly.end_early!(termination_date: Date.new(2025, 1, 31))
    @property.expenses.create!(category: "fees", amount: 500, incurred_on: Date.new(2025, 2, 1))
    charge = @property.developer_charges.create!(kind: "garage", amount: 20_000, due_date: Date.new(2026, 1, 15), payee: "PHD")
    charge.generate_schedule!
    @property.create_purchase_contract!(
      contractual_delivery_date: Date.new(2026, 6, 1),
      delivery_grace_period_days: 30,
      late_payment_penalty_terms: "Penalty recorded only",
      assignment_min_paid_percent: 40,
      assignment_transfer_fee: 12_000,
      handover_date: Date.new(2026, 7, 2)
    )
    @property.comparables.create!(price: 1_250_000, area_sqm: 110, pricing_kind: "cash", listed_on: Date.new(2026, 5, 1), source_url: "https://example.com/comp", notes: "Garden view")
    installment = @property.installments.generated.first
    cheque = @property.cheques.create!(property_installment: installment, number: "4401", bank: "CIB", amount: 80_000, due_date: Date.new(2024, 6, 1), status: "issued")
    cheque.transition_to!("cleared", changed_on: Date.new(2024, 6, 3))
    replacement = @property.cheques.create!(number: "4402", bank: "CIB", amount: 80_000, due_date: Date.new(2024, 7, 1))
    bounced = @property.cheques.create!(number: "4400", bank: "NBE", amount: 80_000, due_date: Date.new(2024, 5, 1), status: "issued")
    bounced.transition_to!("bounced")
    bounced.replace_with!(replacement)
    @property.developer_receipts.create!(property_installment: installment, property_cheque: cheque, number: "DR-1", received_on: Date.new(2024, 6, 4), amount: 80_000)
    statement = @property.developer_statements.create!(statement_on: Date.new(2024, 6, 30), balance: 80_000, notes: "June statement")
    statement.lines.create!(occurred_on: Date.new(2024, 6, 4), description: "Down payment", amount: 80_000, reference: "DR-1")
    attachment = @property.property_attachments.create!(category: "deed")
    attachment.file.attach(io: StringIO.new("%PDF-1.4 deed"), filename: "property-deed.pdf", content_type: "application/pdf")
  end

  test "exports property management data and attachment metadata" do
    zip_data = Family::DataExporter.new(@family).generate_export

    Zip::File.open_buffer(zip_data) do |zip|
      account_line = zip.read("all.ndjson").each_line.find do |line|
        payload = JSON.parse(line)
        payload["type"] == "Account" && payload.dig("data", "id") == @account.id
      end
      accountable = JSON.parse(account_line).dig("data", "accountable")

      assert_equal "Palm Hills", accountable["compound_name"]
      assert_equal "400000.0", accountable["purchase_price"].to_s.sub(/\.0+\z/, ".0")
      assert_equal 4, accountable.dig("installment_plan", "installment_count")
      assert accountable["installments"].any?
      exported = accountable["rent_contracts"].find { |row| row["tenant_name"] == "Export Tenant" }
      assert_equal "Export Tenant", exported["tenant_name"]
      assert_equal "fees", accountable["expenses"].first["category"]
      assert_equal "one_off", exported["raises"].first["source"]
      assert_equal "2025-06-15", exported["termination_date"].to_s
      assert_equal "garage", accountable.dig("developer_charges", 0, "kind")
      assert_equal "Penalty recorded only", accountable.dig("purchase_contract", "late_payment_penalty_terms")
      assert_equal "2026-07-02", accountable.dig("purchase_contract", "handover_date").to_s
      assert_equal "https://example.com/comp", accountable.dig("comparables", 0, "source_url")
      assert_equal "4401", accountable["cheques"].find { |row| row["number"] == "4401" }["number"]
      assert_equal "cleared", accountable["cheques"].find { |row| row["number"] == "4401" }["status"]
      assert_equal "DR-1", accountable.dig("developer_receipts", 0, "number")
      assert_equal "June statement", accountable.dig("developer_statements", 0, "notes")

      manifest = JSON.parse(zip.read("attachments.json"))
      item = manifest["attachments"].find { |attachment| attachment["filename"] == "property-deed.pdf" }
      assert_equal "PropertyAttachment", item["record_type"]
      assert_equal @account.id, item["account_id"]
      assert_equal "deed", item["category"]
    end
  end

  test "imports property management data from an export" do
    zip_data = Family::DataExporter.new(@family).generate_export
    ndjson = nil
    Zip::File.open_buffer(zip_data) { |zip| ndjson = zip.read("all.ndjson") }

    target = Family.create!(name: "Imported Property Family", currency: "USD", locale: "en", date_format: "%Y-%m-%d")
    Family::DataImporter.new(target, ndjson).import!

    imported = target.accounts.find_by!(name: @account.name).property
    assert_equal "Palm Hills", imported.compound_name
    assert_equal BigDecimal("400000"), imported[:purchase_price]
    assert_equal 4, imported.installment_plan.installment_count
    assert imported.installments.any?
    exported = imported.rent_contracts.find { |row| row.tenant_name == "Export Tenant" }
    assert_equal "Export Tenant", exported.tenant_name
    assert_equal "fees", imported.expenses.first.category
    assert_equal 1, exported.rent_raises.count
    assert_equal Date.new(2025, 6, 15), exported.termination_date
    monthly = imported.rent_contracts.find { |row| row.tenant_name == "Monthly Tenant" }
    assert_equal Date.new(2025, 1, 31), monthly.termination_date
    assert monthly.dues.find { |due| due.due_date == Date.new(2025, 2, 1) }.cancelled?
    assert_equal "garage", imported.developer_charges.first.kind
    assert_equal imported.developer_charges.first.id, imported.installments.find_by(kind: "garage").property_developer_charge_id
    assert_equal "Penalty recorded only", imported.purchase_contract.late_payment_penalty_terms
    assert_equal Date.new(2026, 7, 2), imported.purchase_contract.handover_date
    assert_equal BigDecimal("40"), imported.purchase_contract.assignment_min_paid_percent
    assert_equal "https://example.com/comp", imported.comparables.first.source_url
    assert_equal "Garden view", imported.comparables.first.notes
    imported_cheque = imported.cheques.find_by!(number: "4401")
    assert_equal "cleared", imported_cheque.status
    assert_equal "CIB", imported_cheque.bank
    assert imported_cheque.property_installment
    assert_equal "replaced", imported.cheques.find_by!(number: "4400").status
    assert_equal "4402", imported.cheques.find_by!(number: "4400").replacement_cheque.number
    assert_equal "DR-1", imported.developer_receipts.first.number
    assert_equal imported_cheque, imported.developer_receipts.first.property_cheque
    assert_equal "June statement", imported.developer_statements.first.notes
    assert_equal "DR-1", imported.developer_statements.first.lines.first.reference
  end
end
