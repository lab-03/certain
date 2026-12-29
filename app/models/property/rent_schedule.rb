# Builds rent dues from a contract. Period dates are counted from the
# original start date so a 31st start does not drift after February.
# Annual increase compounds on each anniversary of the start date.
# Dues that already have receipts are kept.
class Property::RentSchedule
  FREQUENCIES = Property::InstallmentSchedule::FREQUENCIES
  MAX_DUES = 360

  def initialize(contract)
    @contract = contract
  end

  def periods
    months = FREQUENCIES.fetch(@contract.payment_frequency)
    rows = []
    index = 0

    loop do
      period_start = @contract.start_date + (index * months).months
      break if period_start > @contract.effective_end_date
      raise ArgumentError, "rent schedule cannot exceed #{MAX_DUES} dues" if index >= MAX_DUES

      period_end = [ @contract.start_date + ((index + 1) * months).months - 1.day, @contract.effective_end_date ].min
      rows << { due_date: period_start, period_start: period_start, period_end: period_end }
      index += 1
    end
    rows
  end

  def generate!
    if @contract.receipted_period_conflict?
      raise ArgumentError, I18n.t("property_rent_contracts.update.receipted_overlap")
    end

    currency = @contract.property.account.currency
    dues = periods.map { |period| period.merge(amount: rent_for(period[:period_start], currency)) }

    desired_dates = dues.map { |attrs| attrs[:due_date] }

    PropertyRentDue.transaction do
      @contract.dues.unpaid.where.not(due_date: desired_dates).destroy_all
      dues.each do |attrs|
        existing = @contract.dues.find_by(due_date: attrs[:due_date])
        if existing
          existing.update!(attrs.slice(:period_start, :period_end, :amount)) if existing.received_amount.zero?
        else
          @contract.dues.create!(attrs)
        end
      end
    end
  end

  private
    def rent_for(date, currency)
      Property::MoneyRounding.round(@contract.pricing.amount_on(date), currency)
    end
end
