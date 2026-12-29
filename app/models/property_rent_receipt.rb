class PropertyRentReceipt < ApplicationRecord
  belongs_to :property_rent_due
  has_many :property_attachments, as: :attachable, dependent: :destroy

  validates :amount, numericality: { greater_than: 0 }
  validates :received_on, presence: true
  validates :payment_method, inclusion: { in: PropertyInstallment::PAYMENT_METHODS }, allow_blank: true

  after_destroy :refresh_due_received_amount

  def property
    property_rent_due.property
  end

  private
    def refresh_due_received_amount
      property_rent_due.refresh_received_amount! if property_rent_due.persisted?
    end
end
