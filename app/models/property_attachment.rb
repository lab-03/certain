class PropertyAttachment < ApplicationRecord
  MAX_ATTACHMENTS_PER_RECORD = 20
  MAX_ATTACHMENT_SIZE = 10.megabytes
  ALLOWED_CONTENT_TYPES = GoldAsset::ALLOWED_CONTENT_TYPES
  CATEGORIES = %w[purchase_contract deed floor_plan photos receipts other].freeze

  belongs_to :attachable, polymorphic: true
  has_one_attached :file do |attachable|
    attachable.variant :thumbnail, resize_to_limit: [ 150, 150 ]
  end

  validates :category, inclusion: { in: CATEGORIES }
  validate :validate_file, if: -> { file.attached? }

  def property
    case attachable
    when Property then attachable
    when PropertyInstallment, PropertyInstallmentPayment, PropertyExpense, PropertyRentContract, PropertyRentDue, PropertyRentReceipt, PropertyDeveloperReceipt
      attachable.property
    end
  end

  def account
    property&.account
  end

  private
    def validate_file
      if file.byte_size > MAX_ATTACHMENT_SIZE
        errors.add(:file, :too_large, max_mb: MAX_ATTACHMENT_SIZE / 1.megabyte)
      end

      unless ALLOWED_CONTENT_TYPES.include?(file.content_type)
        errors.add(:file, :invalid_format, file_format: file.content_type)
      end
    end
end
