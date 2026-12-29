# Matches developer cheques, receipts, paid installments, and the latest
# developer statement. It reports mismatches and contract-risk cheques
# without writing ledger entries.
class Property::ChequeReconciliation
  attr_reader :property, :as_of

  def initialize(property, as_of: Date.current)
    @property = property
    @as_of = as_of
  end

  def cheques
    property.cheques.includes(:status_transitions, :replacement_cheque, :property_installment).chronological
  end

  def receipts
    property.developer_receipts.includes(:property_installment, :property_cheque, :property_attachments).chronological
  end

  def statement
    property.developer_statements.chronological.first
  end

  def paid_installments_without_receipt
    paid_installments.reject { |installment| receipt_for_installment?(installment) }
  end

  def cleared_cheques_without_receipt
    cheques.select { |cheque| cheque.status == "cleared" && receipts.none? { |receipt| receipt.property_cheque_id == cheque.id } }
  end

  def receipts_without_installment
    receipts.reject(&:matched?)
  end

  def bounced_unreplaced
    cheques.select(&:bounced_unreplaced?)
  end

  def overdue_cheques
    cheques.select { |cheque| cheque.overdue?(as_of: as_of) }
  end

  def risk_cheques
    cheques.select { |cheque| cheque.contract_risk?(as_of: as_of) }
  end

  def recorded_paid_amount
    property.cost_of_ownership.paid_amount
  end

  def receipt_total
    receipts.sum(BigDecimal("0")) { |receipt| receipt.amount.to_d }
  end

  def statement_balance
    statement&.balance
  end

  def statement_line_total
    statement&.line_total
  end

  def statement_balance_mismatch?
    return false if statement_balance.nil?

    statement_balance.to_d != recorded_paid_amount
  end

  def statement_lines_mismatch?
    return false if statement.nil? || statement.lines.empty?

    statement_line_total != receipt_total
  end

  def mismatches
    items = []
    items << :paid_without_receipt if paid_installments_without_receipt.any?
    items << :cleared_without_receipt if cleared_cheques_without_receipt.any?
    items << :receipt_without_installment if receipts_without_installment.any?
    items << :bounced_unreplaced if bounced_unreplaced.any?
    items << :statement_balance if statement_balance_mismatch?
    items << :statement_lines if statement_lines_mismatch?
    items
  end

  def snapshot
    {
      paid_installments_without_receipt: paid_installments_without_receipt,
      cleared_cheques_without_receipt: cleared_cheques_without_receipt,
      receipts_without_installment: receipts_without_installment,
      bounced_unreplaced: bounced_unreplaced,
      overdue_cheques: overdue_cheques,
      risk_cheques: risk_cheques,
      recorded_paid_amount: recorded_paid_amount,
      receipt_total: receipt_total,
      statement_balance: statement_balance,
      statement_line_total: statement_line_total,
      mismatches: mismatches
    }
  end

  private
    def paid_installments
      property.installments.select { |installment| installment.paid_amount.to_d.positive? }
    end

    def receipt_for_installment?(installment)
      receipts.any? do |receipt|
        receipt.property_installment_id == installment.id ||
          receipt.property_cheque&.property_installment_id == installment.id
      end
    end
end
