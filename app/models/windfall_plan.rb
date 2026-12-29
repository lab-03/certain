# One-off income split. Opening the page never writes: .for returns an
# unsaved record with the column defaults until someone saves the form.
class WindfallPlan < ApplicationRecord
  PERCENT_FORMAT = /\A\d+(\.\d+)?\z/
  PERCENT_FIELDS = %i[discretionary_percent goal_percent investments_percent].freeze

  belongs_to :family
  belongs_to :goal, optional: true

  validates :discretionary_percent, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 100 }
  validates :goal_percent, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 100 }
  validates :investments_percent, numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 100 }
  validate :percents_total_one_hundred
  validate :goal_belongs_to_family

  def self.for(family)
    find_by(family: family) || new(family: family)
  end

  def assign_form(attributes)
    attrs = attributes.to_h.with_indifferent_access
    PERCENT_FIELDS.each { |field| assign_percent_field(field, attrs[field]) }
    self.goal_id = attrs[:goal_id].presence if attrs.key?(:goal_id)
    self
  end

  def percent_total
    PERCENT_FIELDS.sum { |field| public_send(field).to_d }
  end

  private
    def assign_percent_field(field, raw)
      return if raw.nil?

      if raw.to_s.strip.match?(PERCENT_FORMAT)
        public_send(:"#{field}=", raw.to_s.strip)
      else
        errors.add(field, :not_a_number)
      end
    end

    def percents_total_one_hundred
      return if errors[:discretionary_percent].any? || errors[:goal_percent].any? || errors[:investments_percent].any?
      return if percent_total == 100

      errors.add(:base, :percents_must_total_100)
    end

    def goal_belongs_to_family
      return if goal_id.blank?
      return if family&.goals&.exists?(id: goal_id)

      errors.add(:goal_id, :invalid)
    end
end
