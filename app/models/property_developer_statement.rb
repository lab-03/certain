class PropertyDeveloperStatement < ApplicationRecord
  belongs_to :property
  has_many :lines, class_name: "PropertyDeveloperStatementLine", dependent: :destroy

  validates :statement_on, presence: true
  validates :balance, numericality: true, allow_nil: true

  scope :chronological, -> { order(statement_on: :desc, created_at: :desc) }

  def line_total
    lines.sum(BigDecimal("0")) { |line| line.amount.to_d }
  end
end
