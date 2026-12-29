require "test_helper"

class PropertyManagementControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
    @account = accounts(:property)
    @property = @account.property
  end

  test "portfolio lists accessible properties" do
    get properties_path
    assert_response :success
    assert_match @account.name, response.body
    assert_match "Upcoming payments", response.body
    assert_match "Forecast only", response.body
  end

  test "property overview shows next payment analytics and forecast" do
    get account_path(@account, tab: "overview")
    assert_response :success
    assert_match "Next installment", response.body
    assert_match "Analytics", response.body
    assert_match "Forecast only", response.body
  end

  test "creates a payment plan and records a payment" do
    post property_installment_plan_path(@account), params: {
      property_installment_plan: {
        total_amount: 100_000,
        down_payment: 20_000,
        frequency: "annual",
        installment_count: 4,
        start_date: Date.current
      }
    }
    assert_redirected_to account_path(@account, tab: "installments")
    installment = @property.installments.generated.find_by(kind: "installment")
    assert installment

    post property_installment_payments_path(@account, installment), params: {
      property_installment_payment: { amount: installment.amount, paid_on: Date.current }
    }
    assert_redirected_to account_path(@account, tab: "installments")
    assert installment.reload.paid?
  end

  test "creates a rent contract and records a receipt" do
    post property_rent_contracts_path(@account), params: {
      property_rent_contract: {
        tenant_name: "Mona Hassan",
        tenant_phone: "01111111111",
        start_date: Date.current,
        end_date: 1.year.from_now.to_date,
        rent_amount: 12_000,
        payment_frequency: "monthly",
        annual_increase_percent: 10,
        security_deposit: 24_000
      }
    }
    assert_redirected_to account_path(@account, tab: "rent")
    contract = @property.rent_contracts.last
    due = contract.dues.chronological.first

    post property_rent_contract_due_receipts_path(@account, contract, due), params: {
      property_rent_receipt: { amount: due.amount, received_on: Date.current }
    }
    assert due.reload.paid?
  end

  test "creates a property expense" do
    assert_difference "@property.expenses.count", 1 do
      post property_expenses_path(@account), params: {
        property_expense: { category: "maintenance", amount: 750, incurred_on: Date.current, notes: "AC service" }
      }
    end
  end

  test "another family cannot open the property portfolio of this family" do
    sign_in users(:empty)
    get properties_path
    assert_response :success
    refute_match @account.name, response.body
  end

  test "read-only share cannot record an installment payment" do
    installment = @property.installments.create!(kind: "one_off", due_date: Date.current, amount: 1000)
    @account.share_with!(users(:family_member), permission: "read_only")
    sign_in users(:family_member)

    assert_no_difference "PropertyInstallmentPayment.count" do
      post property_installment_payments_path(@account, installment), params: {
        property_installment_payment: { amount: 100, paid_on: Date.current }
      }
    end
    assert_redirected_to account_path(@account)
  end

  test "one-off raise, preview, renewal, forecast, and filters do not return 500" do
    contract = @property.rent_contracts.create!(
      tenant_name: "Mona Hassan",
      start_date: Date.current,
      end_date: 1.year.from_now.to_date,
      rent_amount: 10_000,
      payment_frequency: "monthly",
      status: "active"
    )
    contract.generate_schedule!

    post property_rent_contract_raises_path(@account, contract), params: {
      property_rent_raise: { effective_on: 1.month.from_now.to_date.iso8601, kind: "percent", value: 5 }
    }
    assert_redirected_to account_path(@account, tab: "rent")
    assert_equal 1, contract.rent_raises.count

    get account_path(@account, tab: "rent", preview_date: "not-a-date", preview_value: 5, preview_kind: "percent")
    assert_response :success

    post property_rent_contract_raises_path(@account, contract), params: {
      property_rent_raise: { effective_on: "not-a-date", kind: "percent", value: 5 }
    }
    assert_redirected_to account_path(@account, tab: "rent")

    assert_no_difference "contract.rent_raises.count" do
      post property_rent_contract_raises_path(@account, contract), params: {
        property_rent_raise: { effective_on: 1.month.from_now.to_date.iso8601, kind: "percent", value: 5 }
      }
    end
    assert_redirected_to account_path(@account, tab: "rent")

    rent_raise = contract.rent_raises.one_off.first
    delete property_rent_contract_raise_path(@account, contract, rent_raise)
    assert_redirected_to account_path(@account, tab: "rent")
    assert_equal 0, contract.rent_raises.count

    post renew_property_rent_contract_path(@account, contract), params: {
      property_rent_contract: { start_date: contract.start_date, end_date: contract.end_date, rent_amount: 11_000 }
    }
    assert_redirected_to account_path(@account, tab: "rent")
    assert_equal "active", contract.reload.status

    patch end_contract_property_rent_contract_path(@account, contract), params: { termination_date: Date.current }
    assert_redirected_to account_path(@account, tab: "rent")
    assert_equal Date.current, contract.reload.termination_date

    get account_path(@account, tab: "overview", forecast_months: 12, forecast_bucket: "month", continue_rent: 1)
    assert_response :success
    get account_path(@account, tab: "installments", schedule_status: "overdue")
    assert_response :success
    get properties_path(timeline_days: 30, forecast_months: 12, forecast_bucket: "year")
    assert_response :success
  end

  test "ended contracts cancel later unpaid dues and cannot be ended again" do
    contract = @property.rent_contracts.create!(
      tenant_name: "Ended Tenant",
      start_date: Date.current.beginning_of_month,
      end_date: 3.months.from_now.to_date,
      rent_amount: 8_000,
      payment_frequency: "monthly",
      status: "active"
    )
    contract.generate_schedule!
    later = contract.dues.chronological.find { |due| due.due_date > Date.current }

    get account_path(@account, tab: "rent")
    assert_response :success
    assert_match "Termination date", response.body

    patch end_contract_property_rent_contract_path(@account, contract), params: { termination_date: Date.current }
    assert_redirected_to account_path(@account, tab: "rent")
    assert_equal Date.current, contract.reload.termination_date

    get account_path(@account, tab: "rent")
    assert_response :success
    assert_match "Cancelled", response.body
    refute_match property_rent_contract_due_receipts_path(@account, contract, later), response.body
    refute_match "End contract", response.body

    patch end_contract_property_rent_contract_path(@account, contract), params: { termination_date: Date.current }
    assert_redirected_to account_path(@account, tab: "rent")
    assert_equal Date.current, contract.reload.termination_date
    assert_equal "ended", contract.status

    assert_no_difference "PropertyRentReceipt.count" do
      post property_rent_contract_due_receipts_path(@account, contract, later), params: {
        property_rent_receipt: { amount: later.amount, received_on: Date.current }
      }
    end
    assert_redirected_to account_path(@account, tab: "rent")
    assert_equal 0, later.reload.received_amount
  end

  test "creates a developer charge and shows cost of ownership" do
    post property_developer_charges_path(@account), params: {
      property_developer_charge: {
        kind: "club_membership",
        amount: 30_000,
        due_date: Date.current,
        installment_count: 1
      }
    }
    assert_redirected_to account_path(@account, tab: "installments")
    assert_equal 1, @property.developer_charges.count
    assert_equal "club_membership", @property.installments.last.kind

    get account_path(@account, tab: "overview")
    assert_response :success
    assert_match "Cost of ownership", response.body
    assert_match "Club membership", response.body
    assert_match "Delivery and contract", response.body
  end

  test "rejects invalid developer charge input" do
    assert_no_difference [ "@property.developer_charges.count", "@property.installments.count" ] do
      post property_developer_charges_path(@account), params: {
        property_developer_charge: { kind: "club_membership", amount: 0, due_date: Date.current }
      }
    end
    assert_redirected_to account_path(@account, tab: "installments")
    follow_redirect!
    assert_match(/Amount|greater than/i, flash[:alert].to_s + response.body)

    post property_developer_charges_path(@account), params: {
      property_developer_charge: { kind: "not_a_charge", amount: 1000, due_date: Date.current }
    }
    assert_redirected_to account_path(@account, tab: "installments")
    assert_equal 0, @property.developer_charges.count

    post property_developer_charges_path(@account), params: {
      property_developer_charge: { kind: "garage", amount: 5000, installment_count: 3 }
    }
    assert_redirected_to account_path(@account, tab: "installments")
    assert_equal 0, @property.developer_charges.count
  end

  test "saves contract terms and rejects invalid assignment percent" do
    post property_purchase_contract_path(@account), params: {
      property_purchase_contract: {
        contractual_delivery_date: Date.new(2026, 6, 1),
        delivery_grace_period_days: 45,
        delay_compensation_kind: "percent_of_unit_price_per_month",
        delay_compensation_value: 1,
        delay_compensation_cap: 50_000,
        late_payment_penalty_terms: "Recorded penalty only",
        cancellation_triggers: "Missed three installments",
        assignment_min_paid_percent: 35,
        assignment_transfer_fee: 15_000,
        assignment_requires_developer_approval: true,
        handover_date: Date.new(2026, 7, 1)
      }
    }
    assert_redirected_to account_path(@account, tab: "overview")
    contract = @property.reload.purchase_contract
    assert_equal Date.new(2026, 6, 1), contract.contractual_delivery_date
    assert_equal "Recorded penalty only", contract.late_payment_penalty_terms
    assert_equal Date.new(2026, 6, 1), @property.delivery_date

    patch property_purchase_contract_path(@account), params: {
      property_purchase_contract: { assignment_min_paid_percent: 140 }
    }
    assert_redirected_to account_path(@account, tab: "overview")
    assert_equal BigDecimal("35"), contract.reload.assignment_min_paid_percent

    patch property_purchase_contract_path(@account), params: {
      property_purchase_contract: { delay_compensation_kind: "fixed_per_month", delay_compensation_value: "" }
    }
    assert_redirected_to account_path(@account, tab: "overview")
    assert_equal "percent_of_unit_price_per_month", contract.reload.delay_compensation_kind
  end

  test "editing or deleting a charge installment updates the charge total" do
    post property_developer_charges_path(@account), params: {
      property_developer_charge: {
        kind: "club_membership",
        amount: 40_000,
        installment_count: 2,
        start_date: Date.current,
        frequency: "quarterly"
      }
    }
    charge = @property.developer_charges.last
    first, second = charge.installments.chronological.to_a

    patch property_installment_path(@account, first), params: {
      property_installment: { amount: 25_000, due_date: first.due_date, label: first.label }
    }
    assert_redirected_to account_path(@account, tab: "installments")
    assert_equal BigDecimal("45000"), charge.reload.schedule_amount

    delete property_installment_path(@account, second)
    assert_redirected_to account_path(@account, tab: "installments")
    assert_equal BigDecimal("25000"), charge.reload.schedule_amount
    assert_equal 1, charge.installments.count
  end

  test "an other charge keeps the typed amount and leaves one-off installments alone" do
    existing = @property.installments.create!(kind: "one_off", due_date: Date.current, amount: 5_000, label: "Legal fees")

    post property_developer_charges_path(@account), params: {
      property_developer_charge: { kind: "other", amount: 2_000, due_date: Date.current, installment_count: 1, label: "Admin fee" }
    }
    assert_redirected_to account_path(@account, tab: "installments")
    charge = @property.developer_charges.last
    assert_equal BigDecimal("2000"), charge.amount
    assert_nil existing.reload.property_developer_charge_id
    assert_equal 1, charge.installments.count
  end

  test "destroys an unpaid developer charge and keeps a paid one" do
    post property_developer_charges_path(@account), params: {
      property_developer_charge: { kind: "handover_fees", amount: 8_000, due_date: Date.current, installment_count: 1 }
    }
    charge = @property.developer_charges.last
    delete property_developer_charge_path(@account, charge)
    assert_redirected_to account_path(@account, tab: "installments")
    assert_equal 0, @property.developer_charges.count

    post property_developer_charges_path(@account), params: {
      property_developer_charge: { kind: "handover_fees", amount: 8_000, due_date: Date.current, installment_count: 1 }
    }
    charge = @property.developer_charges.last
    charge.installments.first.record_payment!(amount: 1_000, paid_on: Date.current)
    assert_no_difference "@property.developer_charges.count" do
      delete property_developer_charge_path(@account, charge)
    end
    assert_redirected_to account_path(@account, tab: "installments")
  end

  test "read-only share cannot save charges or contract terms" do
    @account.share_with!(users(:family_member), permission: "read_only")
    sign_in users(:family_member)

    assert_no_difference "@property.developer_charges.count" do
      post property_developer_charges_path(@account), params: {
        property_developer_charge: { kind: "garage", amount: 1000, due_date: Date.current }
      }
    end
    assert_redirected_to account_path(@account)

    assert_no_difference "PropertyPurchaseContract.count" do
      post property_purchase_contract_path(@account), params: {
        property_purchase_contract: { handover_date: Date.current }
      }
    end
    assert_redirected_to account_path(@account)
  end

  test "saves a comparable, rejects unsafe links, and applies a valuation only after confirmation" do
    @property.update!(area_value: 100, area_unit: "sqm")
    post property_comparables_path(@account), params: {
      property_comparable: {
        price: 1_200_000,
        area_sqm: 100,
        pricing_kind: "cash",
        listed_on: Date.current,
        source_url: "https://example.com/listing"
      }
    }
    assert_redirected_to account_path(@account, tab: "overview")
    assert_equal 1, @property.comparables.count

    assert_no_difference "@property.comparables.count" do
      post property_comparables_path(@account), params: {
        property_comparable: { price: 1_000_000, area_sqm: 90, pricing_kind: "cash", listed_on: Date.current, source_url: "javascript:alert(1)" }
      }
    end
    assert_redirected_to account_path(@account, tab: "overview")

    get account_path(@account, tab: "overview", price_basis: "target_total_price", price_amount: 1_300_000)
    assert_response :success
    assert_match "Resale exit calculator", response.body
    assert_match "Comparable listings", response.body
    assert_match "Calculate from", response.body

    submitted = resale_form_params(response.body)
    submitted["price_amount"] = "1400000"
    get account_path(@account, submitted)
    assert_response :success
    resale = @property.resale_exit(submitted)
    assert_equal "target_total_price", submitted["price_basis"]
    assert_equal BigDecimal("1400000"), resale.target_total_price
    assert_match "1,400,000", response.body
    assert_match resale.overprice.to_i.to_s, response.body.gsub(/[^\d]/, "")

    balance_before = @account.balance
    post apply_valuation_property_comparables_path(@account), params: { pricing_kind: "cash" }
    assert_redirected_to account_path(@account, tab: "overview")
    assert_equal balance_before, @account.reload.balance

    post apply_valuation_property_comparables_path(@account), params: { pricing_kind: "cash", confirm: "1" }
    assert_redirected_to account_path(@account, tab: "overview")
    assert_equal BigDecimal("1200000"), @account.reload.balance
  end

  test "read-only share cannot save comparables" do
    @account.share_with!(users(:family_member), permission: "read_only")
    sign_in users(:family_member)

    assert_no_difference "@property.comparables.count" do
      post property_comparables_path(@account), params: {
        property_comparable: { price: 1_000_000, area_sqm: 80, pricing_kind: "cash", listed_on: Date.current }
      }
    end
    assert_redirected_to account_path(@account)
  end

  test "unshared same-family member cannot manage installments" do
    sign_in users(:family_member)
    post property_installment_plan_path(@account), params: {
      property_installment_plan: {
        total_amount: 100_000,
        down_payment: 10_000,
        frequency: "annual",
        installment_count: 2,
        start_date: Date.current
      }
    }
    assert_response :not_found
  end

  private
    def resale_form_params(body)
      document = Nokogiri::HTML(body)
      form = document.css("form").find { |node| node.at_css("[name=price_basis]") }
      raise "resale form missing" unless form

      form.css("input, select").each_with_object({}) do |field, params|
        next if field["name"].blank? || field["type"] == "submit"

        params[field["name"]] = field["value"].presence || field.at_css("option[selected]")&.[]("value")
      end
    end
end
