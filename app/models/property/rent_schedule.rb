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

  def generate!
    currency = @contract.property.account.currency
    months = FREQUENCIES.fetch(@contract.payment_frequency)
    dues = []
    index = 0

    loop do
      period_start = @contract.start_date + (index * months).months
      break if period_start > @contract.end_date
      raise ArgumentError, "rent schedule cannot exceed #{MAX_DUES} dues" if index >= MAX_DUES

      period_end = [ @contract.start_date + ((index + 1) * months).months - 1.day, @contract.end_date ].min
      dues << {
        due_date: period_start,
        period_start: period_start,
        period_end: period_end,
        amount: rent_for(period_start, currency)
      }
      index += 1
    end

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
