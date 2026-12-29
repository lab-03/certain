class PropertyCheque < ApplicationRecord
  STATUSES = %w[issued cleared bounced replaced returned].freeze
  OPEN_STATUSES = %w[issued].freeze

  belongs_to :property
  belongs_to :property_installment, optional: true
  belongs_to :property_installment_payment, optional: true
  belongs_to :replacement_cheque, class_name: "PropertyCheque", optional: true
  has_many :replaced_cheques, class_name: "PropertyCheque", foreign_key: :replacement_cheque_id, dependent: :nullify, inverse_of: :replacement_cheque
  has_many :status_transitions, class_name: "PropertyChequeStatusTransition", dependent: :destroy
  has_many :developer_receipts, class_name: "PropertyDeveloperReceipt", dependent: :nullify

  validates :number, :bank, :due_date, presence: true
  validates :amount, numericality: { greater_than: 0 }
  validates :status, inclusion: { in: STATUSES }
  validate :installment_belongs_to_property
  validate :payment_belongs_to_property
  validate :replacement_belongs_to_property
  validate :replacement_does_not_cycle

  scope :chronological, -> { order(:due_date, :created_at) }
  scope :open, -> { where(status: OPEN_STATUSES) }

  after_create :record_initial_status
  before_destroy :restore_replaced_cheques, prepend: true

  def overdue?(as_of: Date.current)
    status == "issued" && due_date < as_of
  end

  def bounced_unreplaced?
    return true if status == "bounced" && replacement_cheque_id.nil?
    return true if status == "replaced" && replacement_cheque_id.nil? && previously_bounced?

    false
  end

  def contract_risk?(as_of: Date.current)
    bounced_unreplaced? || overdue?(as_of: as_of)
  end

  def transition_to!(new_status, changed_on: Date.current, notes: nil)
    new_status = new_status.to_s
    raise ArgumentError, "unknown cheque status" unless STATUSES.include?(new_status)
    return self if status == new_status

    previous = status
    transaction do
      update!(status: new_status)
      status_transitions.create!(from_status: previous, to_status: new_status, changed_on: changed_on, notes: notes)
    end
    self
  end

  def replace_with!(replacement, changed_on: Date.current, notes: nil)
    raise ArgumentError, "replacement must belong to the same property" unless replacement.property_id == property_id
    raise ArgumentError, "a cheque cannot replace itself" if replacement.id == id
    raise ArgumentError, "replacement would create a cycle" if replacement_cycle?(replacement)

    transaction do
      update!(replacement_cheque: replacement)
      transition_to!("replaced", changed_on: changed_on, notes: notes)
    end
    self
  end

  def replacement_cycle?(replacement)
    seen = {}
    cursor = replacement
    while cursor
      return true if cursor.id == id || seen[cursor.id]

      seen[cursor.id] = true
      cursor = cursor.replacement_cheque
    end
    false
  end

  private
    def record_initial_status
      status_transitions.create!(from_status: nil, to_status: status, changed_on: Date.current)
    end

    def installment_belongs_to_property
      return if property_installment.nil? || property_installment.property_id == property_id

      errors.add(:property_installment, :invalid)
    end

    def payment_belongs_to_property
      return if property_installment_payment.nil?
      return if property_installment_payment.property.id == property_id

      errors.add(:property_installment_payment, :invalid)
    end

    def replacement_belongs_to_property
      return if replacement_cheque.nil?
      return if replacement_cheque.property_id == property_id && replacement_cheque.id != id

      errors.add(:replacement_cheque, :invalid)
    end

    def replacement_does_not_cycle
      return if replacement_cheque.nil? || !replacement_cycle?(replacement_cheque)

      errors.add(:replacement_cheque, :invalid)
    end

    def previously_bounced?
      status_transitions.any? { |transition| transition.from_status == "bounced" || transition.to_status == "bounced" }
    end

    def restore_replaced_cheques
      replaced_cheques.find_each do |original|
        previous = original.status_transitions.chronological.reverse_each.find { |transition| transition.to_status == "replaced" }&.from_status
        previous = "bounced" if previous.blank? || !STATUSES.include?(previous)
        original.update_columns(replacement_cheque_id: nil, status: previous, updated_at: Time.current)
        original.status_transitions.create!(from_status: "replaced", to_status: previous, changed_on: Date.current)
      end
    end
end
