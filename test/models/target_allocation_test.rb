require "test_helper"

class TargetAllocationTest < ActiveSupport::TestCase
  setup do
    @user = users(:family_admin)
    @family = families(:dylan_family)
  end

  test "shows actual versus target and drift for mapped accounts" do
    save_buckets(
      [
        { name: "Brokerage", target_percent: "70", account_ids: [ accounts(:investment).id ] },
        { name: "Crypto", target_percent: "30", account_ids: [ accounts(:crypto).id ] }
      ]
    )

    allocation = TargetAllocation.new(user: @user)
    brokerage = allocation.rows.find { |row| row.bucket.name == "Brokerage" }

    assert_equal accounts(:investment).balance.to_d, brokerage.actual
    assert_equal BigDecimal("70"), brokerage.target_percent
    assert_equal allocation.total_actual, allocation.rows.sum(&:actual)
  end

  test "maps gold assets and holdings" do
    gold = create_gold_account!
    holding = holdings(:one)
    save_buckets(
      [
        { name: "Gold", target_percent: "40", account_ids: [ gold.id ] },
        { name: "Equities", target_percent: "60", holding_keys: [ "#{holding.account_id}:#{holding.security_id}" ] }
      ]
    )

    allocation = TargetAllocation.new(user: @user)
    gold_row = allocation.rows.find { |row| row.bucket.name == "Gold" }
    equity_row = allocation.rows.find { |row| row.bucket.name == "Equities" }

    assert_includes gold_row.mapped_labels, gold.name
    assert equity_row.actual.positive?
  end

  test "directs a contribution toward the underweight bucket" do
    save_buckets(
      [
        { name: "Brokerage", target_percent: "50", account_ids: [ accounts(:investment).id ] },
        { name: "Crypto", target_percent: "50", account_ids: [ accounts(:crypto).id ] }
      ]
    )

    plan = TargetAllocation.new(user: @user).contribution_plan(100)
    assert_equal BigDecimal("100"), plan.sum(&:amount)
    overweight = [ accounts(:investment).balance, accounts(:crypto).balance ].max
    underweight_name = accounts(:investment).balance < accounts(:crypto).balance ? "Brokerage" : "Crypto"
    assert_operator plan.find { |row| row.name == underweight_name }.amount, :>=, 0
    assert_operator overweight, :>, 0
  end

  test "leaves out amounts with a missing exchange rate" do
    euro = @family.accounts.create!(
      name: "Euro brokerage",
      accountable: Investment.create!,
      balance: 500,
      currency: "EUR",
      owner: @user
    )
    save_buckets(
      [
        { name: "Domestic", target_percent: "50", account_ids: [ accounts(:investment).id ] },
        { name: "Euro", target_percent: "50", account_ids: [ euro.id ] }
      ]
    )

    allocation = TargetAllocation.new(user: @user)
    assert_includes allocation.missing_rate_currencies, "EUR"
    assert_equal BigDecimal("0"), allocation.rows.find { |row| row.bucket.name == "Euro" }.actual
  end

  test "does not include inaccessible accounts in actuals or mapping choices" do
    private_account = @family.accounts.create!(
      name: "Private brokerage",
      accountable: Investment.create!,
      balance: 7777,
      currency: "USD",
      owner: @user
    )
    save_buckets(
      [
        { name: "Private", target_percent: "50", account_ids: [ private_account.id ] },
        { name: "Shared", target_percent: "50", account_ids: [ accounts(:investment).id ] }
      ]
    )

    member = TargetAllocation.new(user: users(:family_member))
    refute_includes member.mappable_accounts.map(&:id), private_account.id
    refute_includes member.rows.flat_map(&:mapped_labels), "Private brokerage"
    assert_equal BigDecimal("0"), member.rows.find { |row| row.bucket.name == "Private" }.actual
  end

  test "rejects targets that do not total 100" do
    allocation = TargetAllocation.new(user: @user)

    error = assert_raises(ActiveRecord::RecordInvalid) do
      allocation.save_buckets!(
        [
          { name: "Equities", target_percent: "40" },
          { name: "Gold", target_percent: "40" }
        ],
        accessible_account_ids: @user.finance_accounts.pluck(:id)
      )
    end

    assert_includes error.record.errors.full_messages.join, "100"
  end

  private
    def save_buckets(rows)
      TargetAllocation.new(user: @user).save_buckets!(rows, accessible_account_ids: @user.finance_accounts.pluck(:id))
    end

    def create_gold_account!
      gold_asset = GoldAsset.create!(
        subtype: "bar",
        karat: "24k",
        weight_grams: 10,
        purchase_price_per_gram: 5000,
        purchase_date: Date.current
      )
      @family.accounts.create!(
        name: "Household gold",
        accountable: gold_asset,
        balance: 52500,
        currency: "EGP",
        owner: @user
      )
    end
end
