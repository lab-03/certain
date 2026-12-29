require "test_helper"

class PaydayAllocatorTest < ActiveSupport::TestCase
  include EntriesTestHelper

  setup do
    @user = users(:family_admin)
    @family = families(:dylan_family)
  end

  test "defaults to a 50 30 20 split and amounts add up" do
    allocator = PaydayAllocator.new(user: @user, amount: "1000")

    assert_equal [ "Needs", "Wants", "Investments" ], allocator.buckets.map(&:name)
    assert_equal [ BigDecimal("500"), BigDecimal("300"), BigDecimal("200") ], allocator.splits.map(&:amount)
    assert_equal BigDecimal("1000"), allocator.splits.sum(&:amount)
  end

  test "uses a chosen income deposit" do
    entry = create_transaction(account: accounts(:depository), amount: -2500, name: "Salary", date: Date.current)
    allocator = PaydayAllocator.new(user: @user, entry_id: entry.id)

    assert_equal BigDecimal("2500"), allocator.source_amount
    assert_equal "entry:#{entry.id}", allocator.source_key
  end

  test "rejects a non-numeric typed amount" do
    allocator = PaydayAllocator.new(user: @user, amount: "abc")

    assert_nil allocator.source_amount
    assert_equal :not_a_number, allocator.amount_error
  end

  test "does not list inaccessible deposits or destination accounts" do
    private_account = @family.accounts.create!(
      name: "Private cash",
      accountable: Depository.create!,
      balance: 100,
      currency: "USD",
      owner: @user
    )
    create_transaction(account: private_account, amount: -900, name: "Secret salary", date: Date.current)

    member = PaydayAllocator.new(user: users(:family_member), amount: "100")
    refute_includes member.deposits.map { |deposit| deposit.entry.name }, "Secret salary"
    refute_includes member.destination_accounts.map(&:id), private_account.id
  end

  test "saving buckets never creates ledger transactions" do
    allocator = PaydayAllocator.new(user: @user)
    assert_no_difference "Transaction.count" do
      allocator.save_buckets!(
        [
          { name: "Needs", percent: "50" },
          { name: "Wants", percent: "30" },
          { name: "Investments", percent: "20", destination_account_id: accounts(:investment).id }
        ],
        accessible_account_ids: @user.finance_accounts.pluck(:id)
      )
    end

    assert_equal 3, @family.payday_buckets.count
  end

  test "checklist ticks persist without creating transactions" do
    allocator = PaydayAllocator.new(user: @user, amount: "100")
    allocator.save_buckets!(
      [
        { name: "Needs", percent: "50" },
        { name: "Wants", percent: "30" },
        { name: "Investments", percent: "20" }
      ],
      accessible_account_ids: @user.finance_accounts.pluck(:id)
    )
    allocator = PaydayAllocator.new(user: @user, amount: "100")
    bucket = allocator.buckets.first

    assert_no_difference "Transaction.count" do
      allocator.update_checklist!(allocator.source_key, [ bucket.id ])
    end

    checked = PaydayAllocator.new(user: @user, amount: "100")
    assert checked.splits.first.completed
  end
end
