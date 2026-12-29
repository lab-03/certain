require "test_helper"

class Family::CashRaiseExportTest < ActiveSupport::TestCase
  setup do
    @family = families(:dylan_family)
    @user = users(:family_admin)
    Provider::Registry.stubs(:plaid_provider_for_region).returns(nil)
    CashRaiseCalculator.new(user: @user).save_sources!(
      [ { account_id: accounts(:investment).id, spread_percent: "1.5", fixed_fee: "12", settlement_days: "4", excluded: "1" } ],
      accessible_account_ids: @user.finance_accounts.pluck(:id)
    )
  end

  test "export includes cash raise source settings" do
    assert_includes export_ndjson(@family), "\"type\":\"CashRaiseSource\""
  end

  test "import restores cash raise source settings" do
    target = families(:empty)
    Family::DataImporter.new(target, export_ndjson(@family)).import!

    source = target.cash_raise_sources.first
    assert_equal BigDecimal("1.5"), source.spread_percent
    assert_equal 4, source.settlement_days
    assert source.excluded?
  end

  test "financial reset removes cash raise sources with their accounts" do
    Family::FinancialDataReset.new(user: @user, dry_run: false, confirmed: true).call

    assert_equal 0, @family.cash_raise_sources.count
  end

  private
    def export_ndjson(family)
      zip_data = Family::DataExporter.new(family).generate_export
      ndjson = nil
      Zip::File.open_buffer(zip_data) { |zip| ndjson = zip.read("all.ndjson") }
      ndjson
    end
end
