# Household assumptions for the cash runway forecast. One row per family.
# Opening the page never writes: CashRunwaySetting.for returns an unsaved
# record with the column defaults until someone saves the form.
class CashRunwaySetting < ApplicationRecord
  HORIZON_MONTHS = [ 12, 24 ].freeze
  MONEY_FIELDS = %i[safety_buffer monthly_income_override monthly_spending_override].freeze
  MONEY_FORMAT = /\A\d+(\.\d+)?\z/

  belongs_to :family

  validates :safety_buffer, numericality: { greater_than_or_equal_to: 0 }
  validates :monthly_income_override, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :monthly_spending_override, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :horizon_months, inclusion: { in: HORIZON_MONTHS }
  validate :excluded_categories_belong_to_family

  def self.for(family)
    find_by(family: family) || new(family: family)
  end

  def currency
    family.currency
  end

  # Blank overrides mean "derive from history and recurring". Non-numeric
  # input is refused rather than coerced: "abc".to_d is 0, which would look
  # like a deliberate override of zero.
  def assign_form(attributes)
    attrs = attributes.to_h.with_indifferent_access
    MONEY_FIELDS.each { |field| assign_money_field(field, attrs[field]) }

    self.horizon_months = attrs[:horizon_months] if attrs.key?(:horizon_months)
    self.continue_rent = ActiveModel::Type::Boolean.new.cast(attrs[:continue_rent]) if attrs.key?(:continue_rent)
    self.excluded_category_ids = Array(attrs[:excluded_category_ids]).map(&:presence).compact if attrs.key?(:excluded_category_ids)
    self
  end

  private
    def assign_money_field(field, raw)
      return unless raw || field == :safety_buffer

      if raw.blank?
        public_send(:"#{field}=", field == :safety_buffer ? 0 : nil)
        return
      end

      if raw.to_s.strip.match?(MONEY_FORMAT)
        public_send(:"#{field}=", raw.to_s.strip)
      else
        errors.add(field, :not_a_number)
      end
    end

    def excluded_categories_belong_to_family
      ids = Array(excluded_category_ids).compact
      return if ids.empty?

      found = family.categories.where(id: ids).count
      errors.add(:excluded_category_ids, :invalid) unless found == ids.uniq.size
    end
end
