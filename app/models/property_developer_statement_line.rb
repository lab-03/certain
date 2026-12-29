class PropertyDeveloperStatementLine < ApplicationRecord
  belongs_to :property_developer_statement

  validates :amount, numericality: true

  scope :chronological, -> { order(:occurred_on, :created_at) }
end
