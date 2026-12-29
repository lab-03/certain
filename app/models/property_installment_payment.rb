class PropertyInstallmentPayment < ApplicationRecord
  belongs_to :property_installment
  has_many :property_attachments, as: :attachable, dependent: :destroy

  validates :amount, numericality: { greater_than: 0 }
  validates :paid_on, presence: true
  validates :payment_method, inclusion: { in: PropertyInstallment::PAYMENT_METHODS }, allow_blank: true

  after_destroy :refresh_installment_paid_amount

  def property
    property_installment.property
  end

  private
    def refresh_installment_paid_amount
      property_installment.refresh_paid_amount! if property_installment.persisted?
    end
end
