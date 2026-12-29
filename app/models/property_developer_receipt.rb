class PropertyDeveloperReceipt < ApplicationRecord
  belongs_to :property
  belongs_to :property_installment, optional: true
  belongs_to :property_cheque, optional: true
  has_many :property_attachments, as: :attachable, dependent: :destroy

  validates :number, :received_on, presence: true
  validates :amount, numericality: { greater_than: 0 }
  validate :installment_belongs_to_property
  validate :cheque_belongs_to_property

  scope :chronological, -> { order(:received_on, :created_at) }

  def matched?
    property_installment_id.present? || property_cheque&.property_installment_id.present?
  end

  private
    def installment_belongs_to_property
      return if property_installment.nil? || property_installment.property_id == property_id

      errors.add(:property_installment, :invalid)
    end

    def cheque_belongs_to_property
      return if property_cheque.nil? || property_cheque.property_id == property_id

      errors.add(:property_cheque, :invalid)
    end
end
