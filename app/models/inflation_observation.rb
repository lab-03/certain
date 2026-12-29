class InflationObservation < ApplicationRecord
  belongs_to :family

  validates :currency, :observed_on, presence: true
  validates :index_value, numericality: { greater_than: 0 }
  validates :observed_on, uniqueness: { scope: [ :family_id, :currency ] }
  validates :currency, length: { is: 3 }

  before_validation :normalize_currency

  scope :chronological, -> { order(:observed_on, :created_at) }

  private
    def normalize_currency
      self.currency = currency.to_s.strip.upcase.presence
    end
end
