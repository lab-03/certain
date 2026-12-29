require "test_helper"

class CashRaiseCalculatorsControllerTest < ActionDispatch::IntegrationTest
  setup do
    ensure_tailwind_build
    sign_in @user = users(:family_admin)
  end

  test "planning hub links to cheapest cash" do
    get planning_path

    assert_response :success
    assert_includes response.body, "Cheapest cash"
    assert_includes response.body, cash_raise_calculator_path
  end

  test "renders when a source has a zero balance" do
    accounts(:depository).update!(balance: 0)

    get cash_raise_calculator_path, params: { amount: "1000", needed_by: Date.current.iso8601 }

    assert_response :success
    assert_includes response.body, "Checking Account"
    assert_includes response.body, "No positive balance to convert"
  end

  test "renders when a source has a negative balance" do
    accounts(:depository).update!(balance: -25)

    get cash_raise_calculator_path, params: { amount: "1000", needed_by: Date.current.iso8601 }

    assert_response :success
    assert_includes response.body, "No positive balance to convert"
  end

  test "renders when fees consume a source's whole value" do
    accounts(:investment).update!(balance: 10)
    CashRaiseSource.create!(
      family: families(:dylan_family),
      account: accounts(:investment),
      spread_percent: 0,
      fixed_fee: 10,
      settlement_days: 0
    )

    get cash_raise_calculator_path, params: { amount: "1000", needed_by: Date.current.iso8601 }

    assert_response :success
    assert_includes response.body, "Fees use up the whole value"
  end

  test "ranks sources for a valid amount and date" do
    get cash_raise_calculator_path, params: { amount: "1000", needed_by: Date.current.iso8601 }

    assert_response :success
    assert_includes response.body, "Cheapest cash"
    assert_includes response.body, "Sources that can settle in time"
    assert_includes response.body, "Editable estimate"
    assert_includes response.body, "Planning only"
  end

  test "shows an error for a non-numeric amount" do
    get cash_raise_calculator_path, params: { amount: "abc", needed_by: Date.current.iso8601 }

    assert_response :success
    assert_includes response.body, "Amount must be a number"
    refute_includes response.body, "Sources that can settle in time"
  end

  test "shows an error for an invalid date" do
    get cash_raise_calculator_path, params: { amount: "100", needed_by: "not-a-date" }

    assert_response :success
    assert_includes response.body, "Needed-by date is invalid"
  end

  test "saves source fees" do
    patch cash_raise_calculator_path, params: {
      cash_raise_sources: {
        "0" => {
          account_id: accounts(:investment).id,
          spread_percent: "1.25",
          fixed_fee: "10",
          settlement_days: "3",
          excluded: "0"
        }
      }
    }

    assert_redirected_to cash_raise_calculator_path
    source = CashRaiseSource.find_by!(account: accounts(:investment))
    assert_equal BigDecimal("1.25"), source.spread_percent
    assert_equal BigDecimal("10"), source.fixed_fee
    assert_equal 3, source.settlement_days
  end

  test "rejects a non-numeric spread" do
    patch cash_raise_calculator_path, params: {
      cash_raise_sources: {
        "0" => {
          account_id: accounts(:investment).id,
          spread_percent: "abc",
          fixed_fee: "0",
          settlement_days: "2",
          excluded: "0"
        }
      }
    }

    assert_response :unprocessable_entity
    assert_includes response.body, "spread must be a number"
    assert_nil CashRaiseSource.find_by(account: accounts(:investment))
  end

  test "rejects an inaccessible account" do
    private_account = families(:dylan_family).accounts.create!(
      name: "Private brokerage",
      accountable: Investment.create!,
      balance: 100,
      currency: "USD",
      owner: users(:family_admin)
    )
    sign_in users(:family_member)

    patch cash_raise_calculator_path, params: {
      cash_raise_sources: {
        "0" => {
          account_id: private_account.id,
          spread_percent: "1",
          fixed_fee: "0",
          settlement_days: "1",
          excluded: "0"
        }
      }
    }

    assert_response :unprocessable_entity
    assert_nil CashRaiseSource.find_by(account: private_account)
  end

  test "does not leak another family's accounts" do
    families(:empty).accounts.create!(
      name: "Secret cash",
      accountable: Depository.create!,
      balance: 12345,
      currency: "USD",
      owner: users(:empty)
    )

    get cash_raise_calculator_path, params: { amount: "100", needed_by: Date.current.iso8601 }

    assert_response :success
    refute_includes response.body, "Secret cash"
  end

  test "guest cannot update source settings" do
    guest = users(:family_member)
    guest.update!(role: :guest)
    sign_in guest

    patch cash_raise_calculator_path, params: {
      cash_raise_sources: {
        "0" => {
          account_id: accounts(:investment).id,
          spread_percent: "1",
          fixed_fee: "0",
          settlement_days: "1"
        }
      }
    }

    assert_response :redirect
    assert_nil CashRaiseSource.find_by(account: accounts(:investment))
  end

  test "calculating does not create transactions" do
    assert_no_difference "Transaction.count" do
      get cash_raise_calculator_path, params: { amount: "1000", needed_by: Date.current.iso8601 }
    end

    assert_response :success
  end
end
