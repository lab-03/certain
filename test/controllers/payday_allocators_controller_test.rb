require "test_helper"

class PaydayAllocatorsControllerTest < ActionDispatch::IntegrationTest
  setup do
    ensure_tailwind_build
    sign_in @user = users(:family_admin)
  end

  test "planning hub links to the payday allocator" do
    get planning_path

    assert_response :success
    assert_includes response.body, "Payday allocator"
    assert_includes response.body, payday_allocator_path
  end

  test "shows the default split and checklist after calculating" do
    get payday_allocator_path, params: { amount: "1000" }

    assert_response :success
    assert_includes response.body, "Payday allocator"
    assert_includes response.body, "Needs"
    assert_includes response.body, "Transfer checklist"
    assert_includes response.body, "Planning only"
  end

  test "saves valid buckets" do
    patch payday_allocator_path, params: {
      payday_buckets: {
        "0" => { name: "Needs", percent: "60" },
        "1" => { name: "Wants", percent: "20" },
        "2" => { name: "Investments", percent: "20", destination_account_id: accounts(:investment).id }
      }
    }

    assert_redirected_to payday_allocator_path
    buckets = families(:dylan_family).payday_buckets.ordered
    assert_equal [ BigDecimal("60"), BigDecimal("20"), BigDecimal("20") ], buckets.map(&:percent)
    assert_equal accounts(:investment).id, buckets.last.destination_account_id
  end

  test "rejects percents that do not total 100" do
    patch payday_allocator_path, params: {
      payday_buckets: {
        "0" => { name: "Needs", percent: "50" },
        "1" => { name: "Wants", percent: "30" }
      }
    }

    assert_response :unprocessable_entity
    assert_includes response.body, "percents must total 100"
    assert_equal 0, families(:dylan_family).payday_buckets.count
  end

  test "rejects a non-numeric percent" do
    patch payday_allocator_path, params: {
      payday_buckets: {
        "0" => { name: "Needs", percent: "abc" },
        "1" => { name: "Wants", percent: "30" },
        "2" => { name: "Investments", percent: "20" }
      }
    }

    assert_response :unprocessable_entity
    assert_includes response.body, "percents must be numbers"
  end

  test "rejects a destination account from another family" do
    other = families(:empty).accounts.create!(
      name: "Secret cash",
      accountable: Depository.create!,
      balance: 10,
      currency: "USD",
      owner: users(:empty)
    )

    patch payday_allocator_path, params: {
      payday_buckets: {
        "0" => { name: "Needs", percent: "50", destination_account_id: other.id },
        "1" => { name: "Wants", percent: "30" },
        "2" => { name: "Investments", percent: "20" }
      }
    }

    assert_response :unprocessable_entity
    assert_equal 0, families(:dylan_family).payday_buckets.count
  end

  test "guest cannot update buckets" do
    guest = users(:family_member)
    guest.update!(role: :guest)
    sign_in guest

    patch payday_allocator_path, params: {
      payday_buckets: { "0" => { name: "Needs", percent: "100" } }
    }

    assert_response :redirect
    assert_equal 0, families(:dylan_family).payday_buckets.count
  end

  test "ticking the checklist does not create transactions" do
    patch payday_allocator_path, params: {
      payday_buckets: {
        "0" => { name: "Needs", percent: "50" },
        "1" => { name: "Wants", percent: "30" },
        "2" => { name: "Investments", percent: "20" }
      }
    }
    bucket = families(:dylan_family).payday_buckets.ordered.first
    source_key = PaydayAllocator.new(user: @user, amount: "100").source_key

    assert_no_difference "Transaction.count" do
      patch checklist_payday_allocator_path, params: {
        amount: "100",
        source_key: source_key,
        completed_bucket_ids: [ bucket.id ]
      }
    end

    assert_redirected_to payday_allocator_path(amount: "100")
    assert PaydayChecklistItem.find_by!(payday_bucket: bucket, source_key: source_key).completed?
  end
end
