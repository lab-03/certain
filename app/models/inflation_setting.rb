class InflationSetting < ApplicationRecord
  belongs_to :family

  validates :annual_rate, numericality: { greater_than: -100 }, allow_nil: true

  def self.for(family)
    family.inflation_setting || family.build_inflation_setting
  end
end
