class GoldPriceSnapshot < ApplicationRecord
  KARATS = %w[24k 21k 18k gold_pound].freeze
  CURRENCY = "EGP"
  STALE_AFTER = 12.hours
  POUND_TO_21K_RATIO = 8
  POUND_RATIO_TOLERANCE = 0.25

  validates :karat, presence: true, inclusion: { in: KARATS }
  validates :dealer_buy_price, :dealer_sell_price, numericality: { greater_than: 0 }
  validates :currency, :source, :fetched_at, presence: true
  validate :buy_price_not_above_sell_price

  scope :for_karat, ->(karat) { where(karat: karat) }
  scope :recent_first, -> { order(fetched_at: :desc, created_at: :desc) }

  class << self
    def latest_for(karat)
      for_karat(karat).recent_first.first
    end

    def latest_batch
      latest_fetched_at = maximum(:fetched_at)
      return none if latest_fetched_at.blank?

      where(fetched_at: latest_fetched_at)
    end

    def latest_by_karat
      latest_batch.index_by(&:karat)
    end

    def trend_for(karat, since: 90.days.ago)
      for_karat(karat).where(fetched_at: since..).order(:fetched_at).map do |snapshot|
        {
          date: snapshot.fetched_at.iso8601,
          buy: snapshot.dealer_buy_price.to_f,
          sell: snapshot.dealer_sell_price.to_f
        }
      end
    end

    def stale?(snapshot = latest_batch.first)
      snapshot.blank? || snapshot.fetched_at < STALE_AFTER.ago
    end

    # Persist a complete four-karat board from one source. Incomplete or
    # implausible boards are rejected so a partial scrape cannot mix with
    # older rows or write zeros over a usable valuation.
    def record_board!(quotes, source:, fetched_at: Time.current)
      normalized = normalize_board(quotes)
      validate_board!(normalized)

      existing = unchanged_latest_board(normalized, source)
      if existing
        # Keep last-updated current without adding duplicate trend points.
        existing.each { |snapshot| snapshot.update!(fetched_at: fetched_at) }
        return existing
      end

      transaction do
        KARATS.map do |karat|
          quote = normalized.fetch(karat)
          create!(
            karat: karat,
            dealer_buy_price: quote[:dealer_buy_price],
            dealer_sell_price: quote[:dealer_sell_price],
            currency: CURRENCY,
            source: source,
            fetched_at: fetched_at
          )
        end
      end
    end

    def validate_board!(quotes)
      missing = KARATS - quotes.keys
      raise ArgumentError, "Gold price board is missing #{missing.join(', ')}" if missing.any?

      KARATS.each do |karat|
        quote = quotes.fetch(karat)
        buy = quote[:dealer_buy_price].to_d
        sell = quote[:dealer_sell_price].to_d
        raise ArgumentError, "#{karat} prices must be positive" unless buy.positive? && sell.positive?
        raise ArgumentError, "#{karat} dealer buy price cannot exceed dealer sell price" if buy > sell
      end

      unless quotes["24k"][:dealer_buy_price].to_d > quotes["21k"][:dealer_buy_price].to_d &&
             quotes["21k"][:dealer_buy_price].to_d > quotes["18k"][:dealer_buy_price].to_d
        raise ArgumentError, "Karat buy prices must satisfy 24k > 21k > 18k"
      end

      unless quotes["24k"][:dealer_sell_price].to_d > quotes["21k"][:dealer_sell_price].to_d &&
             quotes["21k"][:dealer_sell_price].to_d > quotes["18k"][:dealer_sell_price].to_d
        raise ArgumentError, "Karat sell prices must satisfy 24k > 21k > 18k"
      end

      expected_pound = quotes["21k"][:dealer_buy_price].to_d * POUND_TO_21K_RATIO
      actual_pound = quotes["gold_pound"][:dealer_buy_price].to_d
      lower = expected_pound * (1 - POUND_RATIO_TOLERANCE)
      upper = expected_pound * (1 + POUND_RATIO_TOLERANCE)
      unless actual_pound.between?(lower, upper)
        raise ArgumentError, "Gold pound price is outside the expected range of 8 × 21k"
      end

      quotes
    end

    private
      def unchanged_latest_board(normalized, source)
        latest = latest_by_karat
        return if latest.size != KARATS.size
        return unless latest.values.all? { |snapshot| snapshot.source == source }

        unchanged = KARATS.all? do |karat|
          snapshot = latest[karat]
          quote = normalized.fetch(karat)
          snapshot.dealer_buy_price.to_d == quote[:dealer_buy_price].to_d &&
            snapshot.dealer_sell_price.to_d == quote[:dealer_sell_price].to_d
        end
        return unless unchanged

        KARATS.map { |karat| latest.fetch(karat) }
      end

      def normalize_board(quotes)
        quotes.to_h.each_with_object({}) do |(karat, quote), board|
          key = karat.to_s
          next unless KARATS.include?(key)

          board[key] = {
            dealer_buy_price: quote[:dealer_buy_price] || quote["dealer_buy_price"],
            dealer_sell_price: quote[:dealer_sell_price] || quote["dealer_sell_price"]
          }
        end
      end
  end

  private
    def buy_price_not_above_sell_price
      return if dealer_buy_price.blank? || dealer_sell_price.blank?
      return if dealer_buy_price <= dealer_sell_price

      errors.add(:dealer_buy_price, :less_than_or_equal_to, count: dealer_sell_price)
    end
end
