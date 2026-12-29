# Actual versus target investment allocation, plus a no-sell contribution plan.
class TargetAllocation
  MAPPABLE_ACCOUNT_TYPES = %w[Investment Crypto GoldAsset].freeze

  BucketRow = Data.define(
    :bucket,
    :actual,
    :target_amount,
    :actual_percent,
    :target_percent,
    :drift_percent,
    :drift_amount,
    :mapped_labels
  )

  attr_reader :user, :family, :as_of

  def initialize(user:, as_of: Date.current)
    @user = user
    @family = user.family
    @as_of = as_of
    @missing_rate_currencies = Set.new
  end

  def currency
    family.currency
  end

  def buckets
    @buckets ||= family.allocation_buckets.ordered.includes(allocation_mappings: [ :account, :security ]).to_a
  end

  def rows
    @rows ||= build_rows
  end

  def total_actual
    rows.sum(&:actual)
  end

  def unmapped_value
    mapped_account_ids = buckets.flat_map { |bucket| bucket.allocation_mappings.map(&:account_id) }.uniq
    mappable_accounts.reject { |account| mapped_account_ids.include?(account.id) && whole_account_mapped?(account) }
                     .sum(BigDecimal("0")) { |account| unmapped_account_value(account) }
  end

  def contribution_plan(amount)
    return [] if buckets.empty?

    Planning::Rebalancer.new(
      buckets: rows.map { |row| { key: row.bucket.id, name: row.bucket.name, current: row.actual, target_percent: row.target_percent } },
      contribution: amount,
      currency: currency
    ).rows
  end

  def mappable_accounts
    @mappable_accounts ||= finance_accounts.where(accountable_type: MAPPABLE_ACCOUNT_TYPES).order(:name).to_a
  end

  def mappable_holdings
    @mappable_holdings ||= mappable_accounts.select { |account| account.accountable_type.in?(%w[Investment Crypto]) }.flat_map do |account|
      account.current_holdings.includes(:security).map { |holding| [ account, holding ] }
    end
  end

  def missing_rate_currencies
    rows
    unmapped_value
    @missing_rate_currencies.to_a.sort
  end

  def save_buckets!(rows, accessible_account_ids:)
    parsed = parse_bucket_rows(rows, accessible_account_ids)
    raise ActiveRecord::RecordInvalid, invalid_bucket_record(parsed[:errors]) if parsed[:errors].any?

    AllocationBucket.transaction do
      existing = family.allocation_buckets.ordered.to_a
      keep_ids = []
      accessible = accessible_account_ids.map(&:to_s)

      parsed[:rows].each_with_index do |row, index|
        bucket = existing.find { |item| item.id.to_s == row[:id].to_s } || family.allocation_buckets.new
        bucket.assign_attributes(name: row[:name], target_percent: row[:target_percent], position: index)
        bucket.save!
        replace_accessible_mappings!(bucket, row, accessible)
        keep_ids << bucket.id
      end

      family.allocation_buckets.where.not(id: keep_ids).find_each(&:destroy!)
    end
  end

  private
    def finance_accounts
      user.finance_accounts.visible.included_in_reports
    end

    def build_rows
      return [] if buckets.empty?

      actuals = buckets.map { |bucket| bucket_actual(bucket) }
      total = actuals.sum
      buckets.each_with_index.map do |bucket, index|
        actual = actuals[index]
        target_percent = bucket.target_percent.to_d
        actual_percent = total.positive? ? (actual / total * 100) : BigDecimal("0")
        target_amount = total.positive? ? Planning::Money.round(total * target_percent / 100, currency) : BigDecimal("0")
        BucketRow.new(
          bucket: bucket,
          actual: actual,
          target_amount: target_amount,
          actual_percent: actual_percent,
          target_percent: target_percent,
          drift_percent: actual_percent - target_percent,
          drift_amount: actual - target_amount,
          mapped_labels: visible_labels(bucket)
        )
      end
    end

    def bucket_actual(bucket)
      bucket.allocation_mappings.sum(BigDecimal("0")) do |mapping|
        next BigDecimal("0") unless finance_accounts.exists?(id: mapping.account_id)

        mapping.holding? ? holding_value(mapping) : account_value(mapping.account)
      end
    end

    def account_value(account)
      convert(account.balance, account.currency) || BigDecimal("0")
    end

    def holding_value(mapping)
      holding = mapping.account.current_holdings.find { |item| item.security_id == mapping.security_id }
      return BigDecimal("0") if holding.nil?

      convert(holding.amount, holding.currency) || BigDecimal("0")
    end

    def unmapped_account_value(account)
      if whole_account_mapped?(account)
        BigDecimal("0")
      elsif account.accountable_type.in?(%w[Investment Crypto])
        mapped_security_ids = AllocationMapping.where(account_id: account.id).where.not(security_id: nil).pluck(:security_id)
        mapped_holdings = account.current_holdings.select { |holding| mapped_security_ids.include?(holding.security_id) }
        mapped_value = mapped_holdings.sum(BigDecimal("0")) { |holding| convert(holding.amount, holding.currency) || BigDecimal("0") }
        [ account_value(account) - mapped_value, BigDecimal("0") ].max
      else
        account_value(account)
      end
    end

    def whole_account_mapped?(account)
      AllocationMapping.where(account_id: account.id, security_id: nil).exists?
    end

    def visible_labels(bucket)
      bucket.allocation_mappings.filter_map do |mapping|
        next unless finance_accounts.exists?(id: mapping.account_id)

        if mapping.holding?
          "#{mapping.account.name} · #{mapping.security.ticker}"
        else
          mapping.account.name
        end
      end
    end

    def convert(amount, from_currency)
      Planning::Money.convert(amount, from_currency, currency, date: as_of, missing: @missing_rate_currencies)
    end

    def parse_bucket_rows(rows, accessible_account_ids)
      errors = []
      accessible = accessible_account_ids.map(&:to_s)
      parsed = Array(rows).filter_map do |row|
        attrs = row.to_h.with_indifferent_access
        name = attrs[:name].to_s.strip
        percent_raw = attrs[:target_percent].to_s.strip
        next if name.blank? && percent_raw.blank?

        if name.blank?
          errors << :name_required
          next
        end

        unless percent_raw.match?(AllocationBucket::PERCENT_FORMAT)
          errors << :percent_not_a_number
          next
        end

        percent = percent_raw.to_d
        if percent <= 0 || percent > 100
          errors << :percent_out_of_range
          next
        end

        account_ids = Array(attrs[:account_ids]).map(&:presence).compact
        holding_keys = Array(attrs[:holding_keys]).map(&:presence).compact
        unless (account_ids - accessible).empty?
          errors << :account_invalid
          next
        end

        holding_keys.each do |key|
          account_id, security_id = key.to_s.split(":", 2)
          unless accessible.include?(account_id) && security_id.present?
            errors << :holding_invalid
          end
        end

        {
          id: attrs[:id],
          name: name,
          target_percent: percent,
          account_ids: account_ids,
          holding_keys: holding_keys
        }
      end

      errors << :too_many_buckets if parsed.size > AllocationBucket::MAX_BUCKETS
      errors << :need_buckets if parsed.empty?
      errors << :percents_must_total_100 if parsed.any? && parsed.sum { |row| row[:target_percent] } != 100
      errors.concat(mapping_conflicts(parsed))
      { rows: parsed, errors: errors.uniq }
    end

    def mapping_conflicts(parsed)
      account_ids = parsed.flat_map { |row| row[:account_ids] }
      holding_keys = parsed.flat_map { |row| row[:holding_keys] }
      errors = []
      errors << :duplicate_mapping if account_ids.uniq.size != account_ids.size
      errors << :duplicate_mapping if holding_keys.uniq.size != holding_keys.size
      holding_account_ids = holding_keys.map { |key| key.split(":", 2).first }
      errors << :duplicate_mapping if (account_ids & holding_account_ids).any?
      errors
    end

    def replace_accessible_mappings!(bucket, row, accessible)
      bucket.allocation_mappings.select { |mapping| accessible.include?(mapping.account_id.to_s) }.each(&:destroy!)

      row[:account_ids].each do |account_id|
        bucket.allocation_mappings.create!(account_id: account_id)
      end

      row[:holding_keys].each do |key|
        account_id, security_id = key.split(":", 2)
        bucket.allocation_mappings.create!(account_id: account_id, security_id: security_id)
      end
    end

    def invalid_bucket_record(errors)
      record = AllocationBucket.new(family: family)
      errors.each { |error| record.errors.add(:base, error) }
      record
    end
end
