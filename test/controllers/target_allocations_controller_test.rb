require "test_helper"

class TargetAllocationsControllerTest < ActionDispatch::IntegrationTest
  setup do
    ensure_tailwind_build
    sign_in @user = users(:family_admin)
  end

  test "planning hub links to target allocation" do
    get planning_path

    assert_response :success
    assert_includes response.body, "Target allocation"
    assert_includes response.body, target_allocation_path
  end

  test "shows the empty allocation page" do
    get target_allocation_path

    assert_response :success
    assert_includes response.body, "Target allocation"
    assert_includes response.body, "No investment buckets yet"
  end

  test "saves buckets mapped to an accessible account" do
    patch target_allocation_path, params: {
      allocation_buckets: {
        "0" => { name: "Brokerage", target_percent: "70", account_ids: [ accounts(:investment).id ] },
        "1" => { name: "Crypto", target_percent: "30", account_ids: [ accounts(:crypto).id ] }
      }
    }

    assert_redirected_to target_allocation_path
    assert_equal 2, families(:dylan_family).allocation_buckets.count
    get target_allocation_path
    assert_includes response.body, "Brokerage"
    assert_includes response.body, "Actual versus target"
  end

  test "rejects targets that do not total 100" do
    patch target_allocation_path, params: {
      allocation_buckets: {
        "0" => { name: "Equities", target_percent: "40" },
        "1" => { name: "Gold", target_percent: "40" }
      }
    }

    assert_response :unprocessable_entity
    assert_includes response.body, "percents must total 100"
    assert_equal 0, families(:dylan_family).allocation_buckets.count
  end

  test "rejects a non-numeric target" do
    patch target_allocation_path, params: {
      allocation_buckets: {
        "0" => { name: "Equities", target_percent: "nope" },
        "1" => { name: "Gold", target_percent: "100" }
      }
    }

    assert_response :unprocessable_entity
    assert_includes response.body, "percents must be numbers"
  end

  test "rejects mapping an inaccessible account" do
    private_account = families(:dylan_family).accounts.create!(
      name: "Private brokerage",
      accountable: Investment.create!,
      balance: 100,
      currency: "USD",
      owner: users(:family_admin)
    )
    sign_in users(:family_member)

    patch target_allocation_path, params: {
      allocation_buckets: {
        "0" => { name: "Private", target_percent: "100", account_ids: [ private_account.id ] }
      }
    }

    assert_response :unprocessable_entity
    assert_equal 0, families(:dylan_family).allocation_buckets.count
  end

  test "does not leak another family's accounts" do
    families(:empty).accounts.create!(
      name: "Secret brokerage",
      accountable: Investment.create!,
      balance: 12345,
      currency: "USD",
      owner: users(:empty)
    )

    get target_allocation_path

    assert_response :success
    refute_includes response.body, "Secret brokerage"
  end

  test "guest cannot update allocation" do
    guest = users(:family_member)
    guest.update!(role: :guest)
    sign_in guest

    patch target_allocation_path, params: {
      allocation_buckets: { "0" => { name: "Equities", target_percent: "100" } }
    }

    assert_response :redirect
    assert_equal 0, families(:dylan_family).allocation_buckets.count
  end
end
