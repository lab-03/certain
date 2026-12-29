require "test_helper"

class Family::PlanningAllocationExportTest < ActiveSupport::TestCase
  setup do
    @family = families(:dylan_family)
    @user = users(:family_admin)
    Provider::Registry.stubs(:plaid_provider_for_region).returns(nil)
    PaydayAllocator.new(user: @user).save_buckets!(
      [
        { name: "Needs", percent: "50", destination_account_id: accounts(:depository).id },
        { name: "Wants", percent: "30" },
        { name: "Investments", percent: "20" }
      ],
      accessible_account_ids: @user.finance_accounts.pluck(:id)
    )
    TargetAllocation.new(user: @user).save_buckets!(
      [
        { name: "Brokerage", target_percent: "100", account_ids: [ accounts(:investment).id ] }
      ],
      accessible_account_ids: @user.finance_accounts.pluck(:id)
    )
    plan = WindfallPlan.for(@family)
    plan.assign_form(
      discretionary_percent: "20",
      goal_percent: "30",
      investments_percent: "50",
      goal_id: goals(:vacation_italy).id
    )
    plan.save!
  end

  test "export includes planning allocation settings" do
    ndjson = export_ndjson(@family)

    assert_includes ndjson, "\"type\":\"PaydayBucket\""
    assert_includes ndjson, "\"type\":\"AllocationBucket\""
    assert_includes ndjson, "\"type\":\"AllocationMapping\""
    assert_includes ndjson, "\"type\":\"WindfallPlan\""
  end

  test "import restores planning allocation settings" do
    ndjson = export_ndjson(@family)
    target = families(:empty)

    Family::DataImporter.new(target, ndjson).import!

    assert_equal 3, target.payday_buckets.count
    assert_equal "Needs", target.payday_buckets.ordered.first.name
    assert_equal 1, target.allocation_buckets.count
    assert_equal 1, target.allocation_buckets.first.allocation_mappings.count
    assert_equal BigDecimal("50"), target.windfall_plan.investments_percent
  end

  test "financial reset clears checklist items and account mappings" do
    bucket = @family.payday_buckets.ordered.first
    PaydayChecklistItem.create!(family: @family, payday_bucket: bucket, source_key: "amount:100.0", completed: true)

    Family::FinancialDataReset.new(user: @user, dry_run: false, confirmed: true).call

    assert_equal 0, @family.payday_checklist_items.count
    assert_equal 0, AllocationMapping.joins(:allocation_bucket).where(allocation_buckets: { family_id: @family.id }).count
    assert_nil @family.payday_buckets.ordered.first.destination_account_id
  end

  private
    def export_ndjson(family)
      zip_data = Family::DataExporter.new(family).generate_export
      ndjson = nil
      Zip::File.open_buffer(zip_data) { |zip| ndjson = zip.read("all.ndjson") }
      ndjson
    end
end
