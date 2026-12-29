class AllocationMapping < ApplicationRecord
  belongs_to :allocation_bucket
  belongs_to :account
  belongs_to :security, optional: true

  validates :account_id, uniqueness: { scope: :security_id }
  validate :account_belongs_to_bucket_family
  validate :holding_requires_investment_account
  validate :whole_account_excludes_holding_maps

  def holding?
    security_id.present?
  end

  private
    def account_belongs_to_bucket_family
      return if account.blank? || allocation_bucket.blank?
      return if account.family_id == allocation_bucket.family_id

      errors.add(:account, :invalid)
    end

    def holding_requires_investment_account
      return unless holding?
      return if account&.accountable_type.in?(%w[Investment Crypto])

      errors.add(:security, :invalid)
    end

    def whole_account_excludes_holding_maps
      return if account.blank?

      siblings = AllocationMapping.where(account_id: account_id).where.not(id: id)
      if holding?
        errors.add(:account, :invalid) if siblings.where(security_id: nil).exists?
      elsif siblings.exists?
        errors.add(:account, :invalid)
      end
    end
end
