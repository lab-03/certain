require "test_helper"

class PropertyChequesAndScenariosControllerTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
    @account = accounts(:property)
    @property = @account.property
    @installment = @property.installments.create!(kind: "installment", due_date: Date.current + 1.month, amount: 50_000, paid_amount: 50_000)
  end

  test "overview shows the hold rent or sell comparison" do
    get account_path(@account, tab: "overview", scenario_horizon_years: 3, scenario_monthly_rent: 8_000, scenario_gold_rate: 6, scenario_usd_rate: 4)
    assert_response :success
    assert_match "Hold, rent, or sell", response.body
    assert_match "Sell now", response.body
    assert_match "Finish and rent", response.body
    assert_match "Hold cash in EGP", response.body
  end

  test "installments tab shows cheque reconciliation and accepts records" do
    get account_path(@account, tab: "installments")
    assert_response :success
    assert_match "Cheques and receipts", response.body

    post property_cheques_path(@account), params: {
      property_cheque: {
        property_installment_id: @installment.id,
        number: "7788",
        bank: "CIB",
        amount: 50_000,
        due_date: Date.current - 1.day,
        status: "issued"
      }
    }
    assert_redirected_to account_path(@account, tab: "installments")
    cheque = @property.cheques.find_by!(number: "7788")

    patch property_cheque_path(@account, cheque), params: { property_cheque: { status: "cleared" } }
    assert_redirected_to account_path(@account, tab: "installments")
    assert_equal "cleared", cheque.reload.status
    assert_equal 2, cheque.status_transitions.count

    post property_developer_receipts_path(@account), params: {
      property_developer_receipt: {
        property_installment_id: @installment.id,
        property_cheque_id: cheque.id,
        number: "RC-1",
        received_on: Date.current,
        amount: 50_000
      }
    }
    assert_redirected_to account_path(@account, tab: "installments")
    assert_equal 1, @property.developer_receipts.count

    post property_developer_statements_path(@account), params: {
      property_developer_statement: { statement_on: Date.current, balance: 50_000 },
      property_developer_statement_lines: [
        { occurred_on: Date.current, description: "Installment", amount: 50_000, reference: "RC-1" }
      ]
    }
    assert_redirected_to account_path(@account, tab: "installments")
    assert_equal 1, @property.developer_statements.count
    assert_equal 1, @property.developer_statements.first.lines.count

    get account_path(@account, tab: "installments")
    assert_response :success
    assert_match "7788", response.body
    assert_match "RC-1", response.body
  end

  test "rejects invalid cheque and receipt input" do
    assert_no_difference "@property.cheques.count" do
      post property_cheques_path(@account), params: {
        property_cheque: { number: "", bank: "CIB", amount: 0, due_date: Date.current }
      }
    end
    assert_redirected_to account_path(@account, tab: "installments")

    assert_no_difference "@property.developer_receipts.count" do
      post property_developer_receipts_path(@account), params: {
        property_developer_receipt: { number: "RC-0", received_on: Date.current, amount: 0 }
      }
    end
    assert_redirected_to account_path(@account, tab: "installments")
  end

  test "read-only share cannot save cheques or receipts" do
    @account.share_with!(users(:family_member), permission: "read_only")
    sign_in users(:family_member)

    assert_no_difference [ "@property.cheques.count", "@property.developer_receipts.count" ] do
      post property_cheques_path(@account), params: {
        property_cheque: { number: "1", bank: "CIB", amount: 100, due_date: Date.current }
      }
      post property_developer_receipts_path(@account), params: {
        property_developer_receipt: { number: "R", received_on: Date.current, amount: 100 }
      }
    end
    assert_redirected_to account_path(@account)
  end

  test "cheque receipt and statement delete controls are not nested in update forms" do
    cheque = @property.cheques.create!(number: "RV-DEL", bank: "CIB", amount: 10_000, due_date: Date.current)
    receipt = @property.developer_receipts.create!(number: "RC-DEL", received_on: Date.current, amount: 10_000)
    statement = @property.developer_statements.create!(statement_on: Date.current, balance: 10_000)

    get account_path(@account, tab: "installments")
    assert_response :success

    document = Nokogiri::HTML(response.body)
    update_form = document.css("form").find { |form| form["action"] == property_cheque_path(@account, cheque) && form.at_css("input[name=_method][value=patch]") }
    assert update_form, "cheque update form missing"
    assert_nil update_form.at_css("input[name=_method][value=delete]"), "remove cheque must not sit inside the update form"
    assert_nil update_form.at_css("button, input[type=submit]")&.then { |node| node if node.text.include?("Remove cheque") }

    delete_form = document.css("form").find { |form| form["action"] == property_cheque_path(@account, cheque) && form.at_css("input[name=_method][value=delete]") }
    assert delete_form, "remove cheque must submit its own delete form"
    assert_nil delete_form.ancestors("form").first

    receipt_form = document.css("form").find { |form| form["action"] == property_developer_receipt_path(@account, receipt) && form.at_css("input[name=_method][value=delete]") }
    statement_form = document.css("form").find { |form| form["action"] == property_developer_statement_path(@account, statement) && form.at_css("input[name=_method][value=delete]") }
    assert receipt_form
    assert statement_form
    assert_nil receipt_form.ancestors("form").first
    assert_nil statement_form.ancestors("form").first
  end

  test "another family cannot manage cheques" do
    sign_in users(:empty)
    post property_cheques_path(@account), params: {
      property_cheque: { number: "1", bank: "CIB", amount: 100, due_date: Date.current }
    }
    assert_response :not_found
  end

  test "comparison form keeps resale fees so sell proceeds match the calculator" do
    @property.remember_purchase!(price: 1_000_000, date: Date.new(2025, 1, 1))
    @property.installments.create!(kind: "installment", due_date: Date.new(2026, 6, 1), amount: 1_000_000, paid_amount: 400_000)
    @property.create_purchase_contract!(assignment_transfer_fee: 10_000)

    get account_path(
      @account,
      tab: "overview",
      price_basis: "target_total_price",
      price_amount: 1_200_000,
      transfer_fee_kind: "fixed",
      transfer_fee_value: 10_000,
      broker_kind: "percent",
      broker_value: 2,
      tax_kind: "percent",
      tax_value: 2.5,
      tax_base: "total_price",
      scenario_price_basis: "target_total_price",
      scenario_price_amount: 1_200_000
    )
    assert_response :success

    submitted = comparison_form_params(response.body)
    get account_path(@account, submitted)
    assert_response :success

    resale = @property.resale_exit(submitted.merge("price_basis" => "target_total_price", "price_amount" => "1200000"))
    comparison = @property.scenario_comparison(submitted)
    assert_equal BigDecimal("2"), comparison.resale.broker_value.to_d
    assert_equal resale.net_proceeds, comparison.sell[:cash_in]
    assert_equal resale.net_proceeds, comparison.resale.net_proceeds
    assert_operator comparison.resale.broker_commission, :>, 0
  end

  test "replacement cycle is rejected and deleting a replacement restores the bounced cheque" do
    original = @property.cheques.create!(number: "RV-100", bank: "CIB", amount: 10_000, due_date: Date.current + 3.days, status: "issued")
    original.transition_to!("bounced")
    replacement = @property.cheques.create!(number: "RV-100-R", bank: "CIB", amount: 10_000, due_date: Date.current + 10.days)

    patch property_cheque_path(@account, original), params: { property_cheque: { replacement_cheque_id: replacement.id } }
    assert_redirected_to account_path(@account, tab: "installments")
    assert_equal "replaced", original.reload.status

    patch property_cheque_path(@account, replacement), params: { property_cheque: { replacement_cheque_id: original.id } }
    assert_redirected_to account_path(@account, tab: "installments")
    follow_redirect!
    assert_match(/cycle|invalid/i, flash[:alert].to_s + response.body)
    assert_nil replacement.reload.replacement_cheque_id
    assert_equal "issued", replacement.status

    delete property_cheque_path(@account, replacement)
    assert_redirected_to account_path(@account, tab: "installments")
    assert_equal "bounced", original.reload.status
    assert original.bounced_unreplaced?

    get account_path(@account, tab: "installments")
    assert_response :success
    assert_match "contract at risk", response.body
  end

  test "switching resale basis on the rendered form carries the derived amount" do
    @property.remember_purchase!(price: 1_000_000, date: Date.new(2025, 1, 1))
    @property.installments.create!(kind: "installment", due_date: Date.new(2026, 6, 1), amount: 1_000_000, paid_amount: 400_000)

    get account_path(@account, tab: "overview", price_basis: "target_total_price", price_amount: 1_200_000, transfer_fee_value: 0, broker_value: 0, tax_value: 0)
    assert_response :success

    submitted = resale_form_params(response.body)
    first = @property.resale_exit(submitted)
    submitted["price_basis"] = "overprice"
    get account_path(@account, submitted)
    assert_response :success

    switched = resale_form_params(response.body)
    resale = @property.resale_exit(switched)
    assert_equal "overprice", switched["price_basis"]
    assert_equal first.overprice, resale.overprice
    assert_equal first.target_total_price, resale.target_total_price
    assert_equal first.overprice, BigDecimal(switched["price_amount"])
  end

  private
    def resale_form_params(body)
      form_params(body, "[name=price_basis]")
    end

    def comparison_form_params(body)
      form_params(body, "[name=scenario_horizon_years]")
    end

    def form_params(body, marker)
      document = Nokogiri::HTML(body)
      form = document.css("form").find { |node| node.at_css(marker) }
      raise "form missing" unless form

      form.css("input, select").each_with_object({}) do |field, params|
        next if field["name"].blank? || field["type"] == "submit"

        params[field["name"]] = field["value"].presence || field.at_css("option[selected]")&.[]("value")
      end
    end
end
