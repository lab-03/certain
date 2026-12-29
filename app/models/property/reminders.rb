# Builds the morning property-payment reminder set for one user.
# Dates follow the family's resolved time zone. Paid, cancelled, in-grace,
# renewed, and inaccessible rows are left out, including at send time.
class Property::Reminders
  MORNING_HOUR = 8
  MORNING_END_HOUR = 12
  DEFAULT_LEAD_DAYS = 3
  DEFAULT_CONTRACT_LEAD_DAYS = 30
  MAX_LEAD_DAYS = 30
  MAX_CONTRACT_LEAD_DAYS = 90
  DELIVERY_TTL = 12.hours

  Item = Struct.new(:kind, :account, :tab, :remindable, keyword_init: true) do
    def key
      { "kind" => kind, "remindable_type" => remindable.class.name, "remindable_id" => remindable.id,
        "account_id" => account.id, "tab" => tab }
    end
  end

  attr_reader :user, :now

  def initialize(user, now: Time.current)
    @user = user
    @now = now
  end

  def self.deliver_due!(now: Time.current)
    User.where(active: true).find_each do |user|
      new(user, now: now).deliver_if_due!
    end
  end

  def self.path_for(items)
    accounts = items.map { |item| item.is_a?(Item) ? item.account : item["account_id"] }.uniq
    tabs = items.map { |item| item.is_a?(Item) ? item.tab : item["tab"] }.uniq
    return "/properties" unless accounts.one?

    account_id = accounts.first.respond_to?(:id) ? accounts.first.id : accounts.first
    tab = tabs.one? ? tabs.first : "overview"
    "/accounts/#{account_id}?tab=#{tab}"
  end

  def deliver_if_due!
    return unless due_to_send?

    digest = PropertyReminderDigest.find_by(user: user, local_date: local_date)
    if digest
      finish_digest_delivery!(digest)
      return digest
    end

    current_items = due_items
    return if current_items.empty?
    return unless delivery_possible?

    digest = record_digest!(current_items)
    finish_digest_delivery!(digest)
    digest
  end

  def self.recover_incomplete_digests!(now: Time.current)
    PropertyReminderDigest.where.missing(:push_deliveries).find_each do |digest|
      reminders = new(digest.user, now: now)
      next unless reminders.due_to_send?
      next unless digest.local_date == reminders.local_date

      reminders.finish_digest_delivery!(digest)
    end
  end

  def due_to_send?
    return false unless user.active? && user.property_reminders_enabled?

    hour = local_time.hour
    hour >= MORNING_HOUR && hour < MORNING_END_HOUR
  end

  def due_items
    return [] unless user.property_reminders_enabled?

    items = []
    accessible_properties.each do |account|
      property = account.property
      items.concat(installment_items(account, property)) if user.property_installment_reminders_enabled?
      items.concat(rent_items(account, property)) if user.property_rent_reminders_enabled?
      items.concat(contract_items(account, property)) if user.property_contract_reminders_enabled?
    end
    items.reject { |item| already_dispatched?(item) }
  end

  def remaining_items(stored_items)
    Array(stored_items).filter_map do |stored|
      item = hydrate(stored)
      item if item && still_eligible?(item)
    end
  end

  def local_time
    now.in_time_zone(user.family.resolved_time_zone)
  end

  def local_date
    local_time.to_date
  end

  def finish_digest_delivery!(digest)
    return unless digest.still_relevant?

    PushDelivery.record_for_digest!(digest)
    PushDelivery.enqueue_digest_deliveries(digest)
  end

  private
    def delivery_possible?
      web_ready = WebPushSubscription.channel_ready? && user.web_push_subscriptions.any?(&:eligible?)
      apns_ready = PushSubscription.channel_ready? && user.push_subscriptions.any?(&:eligible?)
      web_ready || apns_ready
    end

    def accessible_properties
      user.accessible_accounts
        .where(accountable_type: "Property", status: %w[active draft])
        .includes(accountable: [ :installments, { rent_contracts: [ :dues, :renewal ] } ])
    end

    def installment_items(account, property)
      lead = user.property_installment_lead_days
      property.installments.filter_map do |installment|
        next if installment.paid?

        kind = installment_kind(installment, lead)
        Item.new(kind: kind, account: account, tab: "installments", remindable: installment) if kind
      end
    end

    def installment_kind(installment, lead)
      return if installment.paid?

      today = local_date
      if user.property_overdue_reminders_enabled? && installment.overdue?(as_of: today) &&
          installment.grace_ends_on + 1 >= enabled_on
        "installment_overdue"
      elsif user.property_due_date_reminders_enabled? && installment.due_date == today
        "installment_due"
      elsif lead.positive? && installment.due_date > today && installment.due_date <= today + lead
        "installment_upcoming"
      end
    end

    def rent_items(account, property)
      lead = user.property_rent_lead_days
      property.rent_contracts.flat_map do |contract|
        contract.dues.filter_map do |due|
          next if due.paid? || due.cancelled?

          kind = rent_kind(due, lead)
          Item.new(kind: kind, account: account, tab: "rent", remindable: due) if kind
        end
      end
    end

    def rent_kind(due, lead)
      return if due.paid? || due.cancelled?

      today = local_date
      if user.property_overdue_reminders_enabled? && due.overdue?(as_of: today) && due.due_date + 1 >= enabled_on
        "rent_overdue"
      elsif user.property_due_date_reminders_enabled? && due.due_date == today
        "rent_due"
      elsif lead.positive? && due.due_date > today && due.due_date <= today + lead
        "rent_upcoming"
      end
    end

    def contract_items(account, property)
      lead = user.property_contract_lead_days
      property.rent_contracts.filter_map do |contract|
        next unless contract_ending_due?(contract, lead)

        Item.new(kind: "contract_ending", account: account, tab: "rent", remindable: contract)
      end
    end

    def contract_ending_due?(contract, lead)
      return false unless lead.positive?
      return false if contract.successor? || contract.manually_ended?
      return false unless contract.in_effect?(as_of: local_date)

      end_date = contract.effective_end_date
      end_date >= local_date && end_date <= local_date + lead
    end

    def already_dispatched?(item)
      PropertyReminderDispatch.exists?(
        user: user, remindable: item.remindable, kind: item.kind
      )
    end

    def hydrate(stored)
      account = user.accessible_accounts.find_by(id: stored["account_id"], accountable_type: "Property")
      return unless account

      remindable = find_remindable(stored["remindable_type"], stored["remindable_id"])
      return unless remindable

      Item.new(kind: stored["kind"], account: account, tab: stored["tab"], remindable: remindable)
    end

    def find_remindable(type, id)
      case type
      when "PropertyInstallment" then PropertyInstallment.find_by(id: id)
      when "PropertyRentDue" then PropertyRentDue.find_by(id: id)
      when "PropertyRentContract" then PropertyRentContract.find_by(id: id)
      end
    end

    def still_eligible?(item)
      case item.kind
      when "installment_upcoming", "installment_due", "installment_overdue"
        installment_kind(item.remindable, user.property_installment_lead_days) == item.kind &&
          item.remindable.property.account.id == item.account.id
      when "rent_upcoming", "rent_due", "rent_overdue"
        !item.remindable.cancelled? &&
          rent_kind(item.remindable, user.property_rent_lead_days) == item.kind &&
          item.remindable.property.account.id == item.account.id
      when "contract_ending"
        contract_ending_due?(item.remindable, user.property_contract_lead_days) &&
          item.remindable.property.account.id == item.account.id
      else
        false
      end
    end

    def enabled_on
      user.property_reminders_enabled_on || local_date
    end

    def record_digest!(current_items)
      PropertyReminderDigest.transaction do
        digest = PropertyReminderDigest.create!(
          user: user,
          local_date: local_date,
          path: self.class.path_for(current_items),
          items: current_items.map(&:key)
        )
        current_items.each do |item|
          digest.dispatches.create!(user: user, remindable: item.remindable, kind: item.kind)
        end
        PushDelivery.record_for_digest!(digest)
        digest
      end
    rescue ActiveRecord::RecordNotUnique
      PropertyReminderDigest.find_by!(user: user, local_date: local_date)
    end
end
