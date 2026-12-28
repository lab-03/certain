class GoldAsset < ApplicationRecord
  include Accountable

  CURRENCY = "EGP"
  KARATS = GoldPriceSnapshot::KARATS
  GOLD_POUND_GRAMS = BigDecimal("8.0")
  GOLD_POUND_KARAT = 21
  KARAT_NUMERATORS = {
    "24k" => 24,
    "21k" => 21,
    "18k" => 18,
    "gold_pound" => GOLD_POUND_KARAT
  }.freeze
  PURE_KARAT = 24
  HAWL_DAYS = 354
  MAX_ATTACHMENTS = 10
  MAX_ATTACHMENT_SIZE = 10.megabytes
  ALLOWED_CONTENT_TYPES = %w[
    image/jpeg image/jpg image/png image/gif image/webp
    application/pdf
  ].freeze

  SUBTYPES = {
    "bar" => { short: "Bar", long: "Gold bar" },
    "coin" => { short: "Coin", long: "Gold coin" },
    "jewelry" => { short: "Jewelry", long: "Gold jewelry" },
    "other" => { short: "Other", long: "Other gold" }
  }.freeze

  has_many_attached :attachments, dependent: :purge_later do |attachable|
    attachable.variant :thumbnail, resize_to_limit: [ 150, 150 ]
  end

  attribute :auto_update, :boolean, default: true
  attribute :workmanship_fees, :decimal, default: 0

  validates :subtype, presence: true, inclusion: { in: SUBTYPES.keys }
  validates :karat, presence: true, inclusion: { in: KARATS }
  validates :purchase_price_per_gram, numericality: { greater_than: 0 }
  validates :workmanship_fees, numericality: { greater_than_or_equal_to: 0 }
  validates :weight_grams, numericality: { greater_than: 0 }, unless: :gold_pound?
  validates :coin_quantity, numericality: { greater_than: 0 }, if: :gold_pound?
  validates :manual_buy_price, :manual_sell_price, numericality: { greater_than: 0 }, allow_nil: true
  validate :validate_attachments, if: -> { attachments.attached? }

  before_validation :normalize_gold_pound_weight

  class << self
    def color
      "#D4A017"
    end

    def icon
      "gem"
    end

    def classification
      "asset"
    end

    def karat_options_for_select
      KARATS.map { |karat| [ I18n.t("gold_assets.karats.#{karat}"), karat ] }
    end
  end

  def gold_pound?
    karat == "gold_pound"
  end

  def zakatable?
    !zakat_exempt?
  end

  def effective_units
    gold_pound? ? coin_quantity.to_d : weight_grams.to_d
  end

  # Pure 24K grams. Gold pounds are stored as a coin count; each coin is 8g of
  # 21K, so quantity × 8 × 21/24 = quantity × 7. Bars, jewelry, and other forms
  # convert from stored grams at the holding's karat.
  def pure_24k_grams
    grams = gold_pound? ? coin_quantity.to_d * GOLD_POUND_GRAMS : weight_grams.to_d
    numerator = KARAT_NUMERATORS[karat]
    return BigDecimal("0") if numerator.nil? || grams.blank?

    grams * BigDecimal(numerator.to_s) / BigDecimal(PURE_KARAT.to_s)
  end

  def effective_hawl_start_date
    hawl_start_date.presence || purchase_date.presence || account&.created_at&.to_date || created_at&.to_date
  end

  def hawl_due_date
    start_date = effective_hawl_start_date
    return if start_date.blank?

    start_date + HAWL_DAYS
  end

  def hawl_met?(as_of: Date.current)
    due = hawl_due_date
    due.present? && as_of >= due
  end

  def hawl_days_remaining(as_of: Date.current)
    due = hawl_due_date
    return if due.blank? || as_of >= due

    (due - as_of).to_i
  end

  def hawl_days_overdue(as_of: Date.current)
    due = hawl_due_date
    return 0 if due.blank? || as_of < due

    (as_of - due).to_i
  end

  # Gold pounds are quoted per coin in Egypt; bars, jewelry, and other forms
  # are quoted per gram. The stored column is the unit price for whichever
  # unit the karat uses.
  def purchase_unit_price
    purchase_price_per_gram
  end

  def total_cost
    (effective_units * purchase_unit_price.to_d) + workmanship_fees.to_d
  end

  def latest_snapshot
    GoldPriceSnapshot.latest_for(karat)
  end

  def current_dealer_buy_price
    manual_override_price(manual_buy_price) || latest_snapshot&.dealer_buy_price
  end

  def current_dealer_sell_price
    manual_override_price(manual_sell_price) || latest_snapshot&.dealer_sell_price
  end

  def resale_value
    price = current_dealer_buy_price
    return if price.blank?

    effective_units * price.to_d
  end

  def unrealized_gain_loss
    return if resale_value.nil?

    resale_value - total_cost
  end

  def unrealized_gain_loss_pct
    gain = unrealized_gain_loss
    return if gain.nil? || total_cost.zero?

    (gain / total_cost) * 100
  end

  def dealer_spread
    buy = current_dealer_buy_price
    sell = current_dealer_sell_price
    return if buy.blank? || sell.blank?

    sell.to_d - buy.to_d
  end

  def dealer_spread_pct
    spread = dealer_spread
    buy = current_dealer_buy_price
    return if spread.nil? || buy.to_d.zero?

    (spread / buy.to_d) * 100
  end

  def price_source_name
    return I18n.t("gold_assets.overview.manual_source") if using_manual_prices?

    latest_snapshot&.source
  end

  def prices_updated_at
    return updated_at if using_manual_prices?

    latest_snapshot&.fetched_at
  end

  def prices_stale?
    return false if using_manual_prices?

    GoldPriceSnapshot.stale?(latest_snapshot)
  end

  def using_manual_prices?
    !auto_update? && (manual_buy_price.present? || manual_sell_price.present?)
  end

  def apply_resale_valuation!
    value = resale_value
    return if value.blank? || account.blank?

    account.set_current_balance(value)
  end

  def purge_attachment(attachment)
    with_lock { attachments_attachments.find(attachment.id).destroy! }
  end

  private
    def normalize_gold_pound_weight
      return unless gold_pound?
      return if coin_quantity.blank?

      self.weight_grams = GOLD_POUND_GRAMS * coin_quantity.to_d if weight_grams.blank?
    end

    def manual_override_price(manual_price)
      return if auto_update?
      return if manual_price.blank?

      manual_price
    end

    def validate_attachments
      if attachments.size > MAX_ATTACHMENTS
        errors.add(:attachments, :too_many, max: MAX_ATTACHMENTS)
      end

      attachments.each_with_index do |attachment, index|
        if attachment.byte_size > MAX_ATTACHMENT_SIZE
          errors.add(:attachments, :too_large, index: index + 1, max_mb: MAX_ATTACHMENT_SIZE / 1.megabyte)
        end

        unless ALLOWED_CONTENT_TYPES.include?(attachment.content_type)
          errors.add(:attachments, :invalid_format, index: index + 1, file_format: attachment.content_type)
        end
      end
    end
end
