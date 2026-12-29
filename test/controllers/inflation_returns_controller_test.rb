require "test_helper"

class InflationReturnsControllerTest < ActionDispatch::IntegrationTest
  setup do
    ensure_tailwind_build
    sign_in @user = users(:family_admin)
    @family = families(:dylan_family)
  end

  test "planning hub links to returns after inflation" do
    get planning_path

    assert_response :success
    assert_includes response.body, "Returns after inflation"
    assert_includes response.body, inflation_return_path
  end

  test "renders the four views and missing inflation copy" do
    get inflation_return_path

    assert_response :success
    assert_includes response.body, "Returns after inflation"
    assert_includes response.body, "Household currency"
    assert_includes response.body, "Grams of gold"
    assert_includes response.body, "After inflation"
    assert_includes response.body, "Planning only"
    assert_includes response.body, "does not ship preset CPI figures"
    assert_includes response.body, "Liabilities stay in net worth"
  end

  test "saves an annual rate and a dated index point" do
    patch inflation_return_path, params: { annual_rate: "8.5" }

    assert_redirected_to inflation_return_path
    assert_equal BigDecimal("8.5"), @family.reload.inflation_setting.annual_rate

    patch inflation_return_path, params: {
      inflation_observation: { observed_on: "2025-01-01", index_value: "100", source_note: "Household index" }
    }

    assert_redirected_to inflation_return_path
    observation = @family.inflation_observations.find_by!(observed_on: Date.new(2025, 1, 1))
    assert_equal BigDecimal("100"), observation.index_value
    assert_equal "Household index", observation.source_note
  end

  test "rejects a non-numeric annual rate" do
    patch inflation_return_path, params: { annual_rate: "fast" }

    assert_response :unprocessable_entity
    assert_nil @family.reload.inflation_setting
  end

  test "removes an inflation figure" do
    observation = InflationObservation.create!(family: @family, currency: "USD", observed_on: Date.new(2025, 1, 1), index_value: 100)

    delete observation_inflation_return_path(observation)

    assert_redirected_to inflation_return_path
    assert_nil InflationObservation.find_by(id: observation.id)
  end

  test "does not leak another family's accounts" do
    families(:empty).accounts.create!(
      name: "Secret brokerage",
      accountable: Investment.create!,
      balance: 4242,
      currency: "USD",
      owner: users(:empty)
    )

    get inflation_return_path

    assert_response :success
    refute_includes response.body, "Secret brokerage"
  end

  test "guest cannot save inflation figures" do
    guest = users(:family_member)
    guest.update!(role: :guest)
    sign_in guest

    patch inflation_return_path, params: { annual_rate: "5" }

    assert_response :redirect
    assert_nil @family.reload.inflation_setting
  end

  test "showing returns does not create transactions" do
    assert_no_difference "Transaction.count" do
      get inflation_return_path, params: { start_on: 1.year.ago.to_date.iso8601, end_on: Date.current.iso8601 }
    end

    assert_response :success
  end
end
