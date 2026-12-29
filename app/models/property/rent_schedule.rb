# Builds rent dues from a contract. Annual increase compounds on each
# anniversary of the start date. Amounts stay in the property currency.
class Property::RentSchedule
  FREQUENCIES = Property::InstallmentSchedule::FREQUENCIES

  def initialize(contract)
    @contract = contract
  end

  def generate!
    currency = @contract.property.account.currency
    months = FREQUENCIES.fetch(@contract.payment_frequency)
    dues = []
    period_start = @contract.start_date

    while period_start <= @contract.end_date
      period_end = [ period_start + months.months - 1.day, @contract.end_date ].min
      dues << {
        due_date: period_start,
        period_start: period_start,
        period_end: period_end,
        amount: rent_for(period_start, currency)
      }
      period_start += months.months
    end

    PropertyRentDue.transaction do
      @contract.dues.unpaid.destroy_all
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
      years = years_elapsed(date)
      factor = (1 + (@contract.annual_increase_percent.to_d / 100))**years
      Property::MoneyRounding.round(@contract.rent_amount.to_d * factor, currency)
    end

    def years_elapsed(date)
      years = date.year - @contract.start_date.year
      anniversary = @contract.start_date + years.years
      years -= 1 if date < anniversary
      [ years, 0 ].max
    end
end
