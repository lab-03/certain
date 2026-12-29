# Saved conversion assumptions for one account. Opening the calculator never
# writes: unsaved defaults are editable estimates until someone saves.
class CashRaiseSource < ApplicationRecord
  NUMBER_FORMAT = /\A\d+(\.\d+)?\z/

  belongs_to :family
  belongs_to :account

  validates :spread_percent, numericality: { greater_than_or_equal_to: 0, less_than: 100 }
  validates :fixed_fee, numericality: { greater_than_or_equal_to: 0 }
  validates :settlement_days, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :account_id, uniqueness: true
  validate :account_belongs_to_family

  def self.defaults_for(account, household_currency)
    case account.accountable_type
    when "Depository"
      if account.currency == household_currency
        { spread_percent: 0, fixed_fee: 0, settlement_days: 0 }
      else
        { spread_percent: 1, fixed_fee: 0, settlement_days: 1 }
      end
    when "GoldAsset"
      { spread_percent: 0, fixed_fee: 0, settlement_days: 1 }
    when "Investment"
      { spread_percent: BigDecimal("0.5"), fixed_fee: 0, settlement_days: 2 }
    when "Crypto"
      { spread_percent: 1, fixed_fee: 0, settlement_days: 1 }
    else
      { spread_percent: 0, fixed_fee: 0, settlement_days: 0 }
    end
  end

  private
    def account_belongs_to_family
      return if account.blank? || family.blank?
      return if account.family_id == family_id

      errors.add(:account, :invalid)
    end
end
