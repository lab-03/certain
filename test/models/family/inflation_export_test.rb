require "test_helper"

class Family::InflationExportTest < ActiveSupport::TestCase
  setup do
    @family = families(:dylan_family)
    @user = users(:family_admin)
    Provider::Registry.stubs(:plaid_provider_for_region).returns(nil)
    InflationSetting.for(@family).update!(annual_rate: 7.25)
    InflationObservation.create!(
      family: @family,
      currency: "USD",
      observed_on: Date.new(2025, 1, 1),
      index_value: 101.5,
      source_note: "Household index"
    )
  end

  test "export includes inflation settings and figures" do
    ndjson = export_ndjson(@family)

    assert_includes ndjson, "\"type\":\"InflationSetting\""
    assert_includes ndjson, "\"type\":\"InflationObservation\""
  end

  test "import restores inflation settings and figures" do
    target = families(:empty)
    Family::DataImporter.new(target, export_ndjson(@family)).import!

    assert_equal BigDecimal("7.25"), target.inflation_setting.annual_rate
    observation = target.inflation_observations.find_by!(observed_on: Date.new(2025, 1, 1))
    assert_equal BigDecimal("101.5"), observation.index_value
    assert_equal "Household index", observation.source_note
  end

  test "financial reset leaves inflation figures in place" do
    Family::FinancialDataReset.new(user: @user, dry_run: false, confirmed: true).call

    assert_equal BigDecimal("7.25"), @family.reload.inflation_setting.annual_rate
    assert_equal 1, @family.inflation_observations.count
  end

  private
    def export_ndjson(family)
      zip_data = Family::DataExporter.new(family).generate_export
      ndjson = nil
      Zip::File.open_buffer(zip_data) { |zip| ndjson = zip.read("all.ndjson") }
      ndjson
    end
end
