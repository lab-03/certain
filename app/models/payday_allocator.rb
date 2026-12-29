# Splits a chosen income amount into payday buckets and a transfer checklist.
# Never moves money or creates ledger transactions.
class PaydayAllocator
  INCOME_LOOKBACK_DAYS = 90
  INCOME_LIMIT = 25
  AMOUNT_FORMAT = /\A\d+(\.\d+)?\z/
  TRANSFER_KINDS = %w[funds_movement cc_payment investment_contribution loan_payment].freeze

  Split = Data.define(:bucket, :amount, :destination_account, :completed)
  Deposit = Data.define(:entry, :amount, :label)

  attr_reader :user, :family, :as_of, :amount_error

  def initialize(user:, as_of: Date.current, entry_id: nil, amount: nil)
    @user = user
    @family = user.family
    @as_of = as_of
    @entry_id = entry_id.presence
    @typed_amount = amount
    @missing_rate_currencies = Set.new
  end

  def currency
    family.currency
  end

  def buckets
    @buckets ||= PaydayBucket.for_family(family)
  end

  def persisted_buckets?
    buckets.all?(&:persisted?)
  end

  def deposits
    @deposits ||= income_entries.map do |entry|
      converted = convert(entry.amount.abs, entry.currency, entry.date)
      Deposit.new(
        entry: entry,
        amount: converted,
        label: "#{entry.date} · #{entry.name} · #{entry.account.name}"
      )
    end
  end

  def selected_entry
    return if @entry_id.blank?

    deposits.find { |deposit| deposit.entry.id.to_s == @entry_id.to_s }&.entry
  end

  def source_amount
    @source_amount ||= resolve_source_amount
  end

  def source_key
    if selected_entry
      "entry:#{selected_entry.id}"
    elsif source_amount
      "amount:#{Planning::Money.round(source_amount, currency)}"
    end
  end

  def splits
    return [] if source_amount.nil? || buckets.empty?

    amounts = Planning::PercentSplit.call(source_amount, buckets.map(&:percent), currency)
    completed_ids = completed_bucket_ids

    buckets.each_with_index.map do |bucket, index|
      Split.new(
        bucket: bucket,
        amount: amounts[index],
        destination_account: visible_destination(bucket),
        completed: bucket.persisted? && completed_ids.include?(bucket.id)
      )
    end
  end

  def investment_plan
    investment = splits.find { |split| split.bucket.name.casecmp("Investments").zero? }
    return [] if investment.nil? || investment.amount.to_d <= 0

    TargetAllocation.new(user: user, as_of: as_of).contribution_plan(investment.amount)
  end

  def destination_accounts
    finance_accounts.where(accountable_type: %w[Depository Investment Crypto]).order(:name)
  end

  def missing_rate_currencies
    deposits
    source_amount
    @missing_rate_currencies.to_a.sort
  end

  def save_buckets!(rows, accessible_account_ids:)
    parsed = parse_bucket_rows(rows)
    raise ActiveRecord::RecordInvalid, invalid_bucket_record(parsed[:errors]) if parsed[:errors].any?

    PaydayBucket.transaction do
      existing = family.payday_buckets.ordered.to_a
      keep_ids = []

      parsed[:rows].each_with_index do |row, index|
        bucket = existing.find { |item| item.id.to_s == row[:id].to_s } || family.payday_buckets.new
        destination_id = resolved_destination_id(bucket, row[:destination_account_id], accessible_account_ids)
        bucket.assign_attributes(
          name: row[:name],
          percent: row[:percent],
          position: index,
          destination_account_id: destination_id
        )
        bucket.save!
        keep_ids << bucket.id
      end

      family.payday_buckets.where.not(id: keep_ids).find_each(&:destroy!)
    end
  end

  def update_checklist!(source_key, completed_bucket_ids)
    raise ArgumentError, "source is required" if source_key.blank?
    raise ArgumentError, "buckets must be saved first" unless persisted_buckets?

    completed = Array(completed_bucket_ids).map(&:presence).compact
    family.payday_buckets.find_each do |bucket|
      item = PaydayChecklistItem.find_or_initialize_by(
        family: family,
        payday_bucket: bucket,
        source_key: source_key
      )
      item.completed = completed.include?(bucket.id)
      item.save!
    end
  end

  private
    def finance_accounts
      user.finance_accounts.visible.included_in_reports
    end

    def income_entries
      family.entries
            .where(account_id: finance_accounts.where(accountable_type: "Depository").select(:id))
            .where(entryable_type: "Transaction")
            .where("entries.amount < 0")
            .where(date: (as_of - INCOME_LOOKBACK_DAYS)..as_of)
            .excluding_pending
            .excluding_split_parents
            .joins("INNER JOIN transactions ON transactions.id = entries.entryable_id")
            .where.not(transactions: { kind: TRANSFER_KINDS })
            .includes(:account)
            .reverse_chronological
            .limit(INCOME_LIMIT)
    end

    def resolve_source_amount
      if @entry_id.present?
        entry = selected_entry
        return if entry.nil?

        convert(entry.amount.abs, entry.currency, entry.date)
      elsif @typed_amount.present?
        parse_typed_amount
      end
    end

    def parse_typed_amount
      raw = @typed_amount.to_s.strip
      unless raw.match?(AMOUNT_FORMAT)
        @amount_error = :not_a_number
        return
      end

      amount = raw.to_d
      if amount <= 0
        @amount_error = :greater_than_zero
        return
      end

      Planning::Money.round(amount, currency)
    end

    def completed_bucket_ids
      return [] if source_key.blank?

      family.payday_checklist_items.where(source_key: source_key, completed: true).pluck(:payday_bucket_id)
    end

    def visible_destination(bucket)
      account = bucket.destination_account
      return if account.nil?
      return unless finance_accounts.exists?(id: account.id)

      account
    end

    def convert(amount, from_currency, date)
      Planning::Money.convert(amount, from_currency, currency, date: date, missing: @missing_rate_currencies)
    end

    def parse_bucket_rows(rows)
      errors = []
      parsed = Array(rows).filter_map do |row|
        attrs = row.to_h.with_indifferent_access
        name = attrs[:name].to_s.strip
        percent_raw = attrs[:percent].to_s.strip
        next if name.blank? && percent_raw.blank?

        if name.blank?
          errors << :name_required
          next
        end

        unless percent_raw.match?(PaydayBucket::PERCENT_FORMAT)
          errors << :percent_not_a_number
          next
        end

        percent = percent_raw.to_d
        if percent <= 0 || percent > 100
          errors << :percent_out_of_range
          next
        end

        {
          id: attrs[:id],
          name: name,
          percent: percent,
          destination_account_id: attrs[:destination_account_id].presence
        }
      end

      errors << :too_many_buckets if parsed.size > PaydayBucket::MAX_BUCKETS
      errors << :need_buckets if parsed.empty?
      errors << :percents_must_total_100 if parsed.any? && parsed.sum { |row| row[:percent] } != 100
      { rows: parsed, errors: errors.uniq }
    end

    def resolved_destination_id(bucket, submitted_id, accessible_account_ids)
      accessible = accessible_account_ids.map(&:to_s)
      current_id = bucket.destination_account_id
      submitted = submitted_id.to_s.presence

      if submitted.present?
        raise ActiveRecord::RecordInvalid, invalid_bucket_record([ :destination_invalid ]) unless accessible.include?(submitted)
        submitted
      elsif current_id.present? && accessible.exclude?(current_id.to_s)
        current_id
      end
    end

    def invalid_bucket_record(errors)
      record = PaydayBucket.new(family: family)
      errors.each { |error| record.errors.add(:base, error) }
      record
    end
end
