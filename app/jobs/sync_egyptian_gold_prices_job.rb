class SyncEgyptianGoldPricesJob < ApplicationJob
  queue_as :scheduled
  sidekiq_options lock: :until_executed, on_conflict: :log

  REFRESH_CACHE_KEY = "egyptian_gold_prices_refresh"
  REFRESH_THROTTLE = 5.minutes

  def perform(force: false)
    result = Gold::PriceFetcher.new.fetch
    GoldPriceSnapshot.record_board!(result.quotes, source: result.source, fetched_at: result.fetched_at)
    update_gold_accounts
    Rails.cache.write(REFRESH_CACHE_KEY, Time.current, expires_in: REFRESH_THROTTLE) if force
  rescue => e
    DebugLogEntry.capture(
      category: "provider_sync_error",
      level: "error",
      message: "Egyptian gold price sync failed: #{e.class} - #{e.message}",
      source: self.class.name,
      provider_key: "egyptian_gold",
      metadata: { error_class: e.class.name }
    )
    Rails.logger.error("Egyptian gold price sync failed: #{e.class} - #{e.message}")
    raise
  end

  def self.refresh_allowed?
    last_refresh = Rails.cache.read(REFRESH_CACHE_KEY)
    last_refresh.blank? || last_refresh < REFRESH_THROTTLE.ago
  end

  private
    def update_gold_accounts
      GoldAsset.where(auto_update: true).includes(:account).find_each do |gold_asset|
        account = gold_asset.account
        next unless account&.active?

        account.with_lock do
          gold_asset.reload
          value = gold_asset.resale_value
          next if value.blank? || value <= 0

          result = account.set_current_balance(value)
          unless result.success?
            capture_account_failure(gold_asset, account, "Failed to update gold valuation: #{result.error}")
          end
        end
      rescue => e
        capture_account_failure(gold_asset, gold_asset.account, "Error updating gold valuation: #{e.class} - #{e.message}")
      end
    end

    def capture_account_failure(gold_asset, account, message)
      DebugLogEntry.capture(
        category: "provider_sync_error",
        level: "error",
        message: message,
        source: self.class.name,
        provider_key: "egyptian_gold",
        account: account,
        metadata: { gold_asset_id: gold_asset.id }
      )
    end
end
