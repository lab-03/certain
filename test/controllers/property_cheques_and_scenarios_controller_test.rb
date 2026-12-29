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

  test "another family cannot manage cheques" do
    sign_in users(:empty)
    post property_cheques_path(@account), params: {
      property_cheque: { number: "1", bank: "CIB", amount: 100, due_date: Date.current }
    }
    assert_response :not_found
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
      document = Nokogiri::HTML(body)
      form = document.css("form").find { |node| node.at_css("[name=price_basis]") }
      raise "resale form missing" unless form

      form.css("input, select").each_with_object({}) do |field, params|
        next if field["name"].blank? || field["type"] == "submit"

        params[field["name"]] = field["value"].presence || field.at_css("option[selected]")&.[]("value")
      end
    end
end
