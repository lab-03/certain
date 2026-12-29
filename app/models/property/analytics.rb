# Recorded property performance. Figures stay in the property currency.
class Property::Analytics
  CATEGORY_COLORS = Category::COLORS

  attr_reader :property, :as_of

  def initialize(property, as_of: Date.current)
    @property = property
    @as_of = as_of
  end

  def rent_due_to_date
    dues_to_date.sum(BigDecimal("0")) { |due| due.amount.to_d }
  end

  def rent_collected
    property.collected_rent_amount
  end

  def collection_rate
    due = rent_due_to_date
    return if due.zero?

    (([ rent_collected_to_date, due ].min / due) * 100).round(1)
  end

  def on_time_rate
    settled = settled_obligations
    return if settled.empty?

    on_time = settled.count { |row| row[:on_time] }
    ((BigDecimal(on_time) / settled.size) * 100).round(1)
  end

  def gross_yield
    property.rental_yield
  end

  def net_yield
    value = property.account&.balance.to_d
    return if value.zero?

    annual_rent = property.active_rent_contract&.annual_rent.to_d
    expenses = property.expense_total(from: as_of - 1.year, to: as_of)
    (((annual_rent - expenses) / value) * 100).round(2)
  end

  def appreciation_percent
    purchase = property.buying_price_amount
    current = property.account&.balance.to_d
    return if purchase.zero?

    (((current - purchase) / purchase) * 100).round(1)
  end

  def occupancy
    property.current_occupancy(as_of: as_of)
  end

  def expenses_by_category
    property.expenses.group(:category).sum(:amount).transform_values(&:to_d)
  end

  def expense_donut_segments
    expenses_by_category.each_with_index.map do |(category, amount), index|
      { id: category, amount: amount.to_f, color: CATEGORY_COLORS[index % CATEGORY_COLORS.size] }
    end
  end

  def monthly_bars(months: 12)
    start_month = (as_of.beginning_of_month - (months - 1).months)
    rent = monthly_sums(receipt_rows, start_month)
    installments = monthly_sums(payment_rows, start_month)
    expenses = monthly_sums(expense_rows, start_month)

    (0...months).map do |offset|
      month = start_month + offset.months
      income = rent[month].to_d
      outflow = installments[month].to_d + expenses[month].to_d
      {
        date: month,
        label: I18n.l(month, format: :short_month_year),
        short_label: I18n.l(month, format: "%b"),
        income: income.to_f.round(2),
        expense: outflow.to_f.round(2),
        highlighted: month == as_of.beginning_of_month,
        partial: month == as_of.beginning_of_month && as_of < month.end_of_month
      }
    end
  end

  private
    def dues_to_date
      @dues_to_date ||= PropertyRentDue.joins(:property_rent_contract)
                                       .where(property_rent_contracts: { property_id: property.id })
                                       .where(due_date: ..as_of)
                                       .to_a
    end

    def rent_collected_to_date
      dues_to_date.sum(BigDecimal("0")) { |due| due.received_amount.to_d }
    end

    def settled_obligations
      installment_rows = property.installments.includes(:payments).select { |row| row.paid? || row.overdue?(as_of: as_of) }
      due_rows = PropertyRentDue.joins(:property_rent_contract)
                                .where(property_rent_contracts: { property_id: property.id })
                                .includes(:receipts)
                                .select { |due| due.paid? || due.overdue?(as_of: as_of) }
      installment_rows.map do |installment|
        paid_on = installment.payments.map(&:paid_on).max
        { on_time: installment.paid? && paid_on.present? && paid_on <= installment.grace_ends_on }
      end + due_rows.map do |due|
        received_on = due.receipts.map(&:received_on).max
        { on_time: due.paid? && received_on.present? && received_on <= due.due_date }
      end
    end

    def receipt_rows
      PropertyRentReceipt.joins(property_rent_due: :property_rent_contract)
                         .where(property_rent_contracts: { property_id: property.id })
                         .pluck(:received_on, :amount)
    end

    def payment_rows
      PropertyInstallmentPayment.joins(:property_installment)
                                .where(property_installments: { property_id: property.id })
                                .pluck(:paid_on, :amount)
    end

    def expense_rows
      property.expenses.pluck(:incurred_on, :amount)
    end

    def monthly_sums(rows, start_month)
      rows.each_with_object(Hash.new(0)) do |(date, amount), hash|
        next if date < start_month

        hash[date.beginning_of_month] += amount.to_d
      end
    end
end
