class Gold::ZakatCalculator
  NISAB_PURE_GRAMS = BigDecimal("85.0")
  NISAB_21K_GRAMS = BigDecimal("97.14")
  NISAB_18K_GRAMS = BigDecimal("113.33")
  ZAKAT_RATE = BigDecimal("0.025")
  HAWL_DAYS = GoldAsset::HAWL_DAYS
  CURRENCY = GoldAsset::CURRENCY

  Holding = Data.define(
    :account,
    :gold_asset,
    :name,
    :karat,
    :subtype,
    :weight_grams,
    :coin_quantity,
    :pure_24k_grams,
    :resale_value,
    :exempt,
    :hawl_start_date,
    :hawl_due_date,
    :hawl_met,
    :hawl_days_remaining,
    :hawl_days_overdue,
    :share_of_zakat,
    :zakat_due,
    :projected_zakat
  ) do
    def gold_pound?
      karat == "gold_pound"
    end

    def exempt?
      exempt
    end

    def zakatable?
      !exempt
    end
  end

  attr_reader :family, :user, :as_of

  def initialize(family:, user:, as_of: Date.current)
    @family = family
    @user = user
    @as_of = as_of
  end

  def holdings
    @holdings ||= gold_accounts.map { |account| build_holding(account) }
  end

  def zakatable_holdings
    holdings.select(&:zakatable?)
  end

  def holding_for(account)
    holdings.find { |holding| holding.account.id == account.id } || begin
      gold_asset = account.gold_asset
      build_holding(account) if gold_asset
    end
  end

  def total_pure_grams
    zakatable_holdings.sum(BigDecimal("0"), &:pure_24k_grams)
  end

  def total_resale_value
    values = zakatable_holdings.map(&:resale_value)
    return if values.empty?
    return if values.any?(&:nil?)

    values.sum(BigDecimal("0"), &:to_d)
  end

  def nisab_met?
    total_pure_grams >= NISAB_PURE_GRAMS
  end

  def nisab_progress_percent
    return 0 if NISAB_PURE_GRAMS.zero?

    percent = (total_pure_grams / NISAB_PURE_GRAMS) * 100
    [ [ percent, BigDecimal("0") ].max, BigDecimal("100") ].min
  end

  def latest_24k_snapshot
    GoldPriceSnapshot.latest_for("24k")
  end

  def latest_24k_dealer_buy_price
    latest_24k_snapshot&.dealer_buy_price
  end

  def snapshot_available?
    latest_24k_dealer_buy_price.present?
  end

  def nisab_egp_threshold
    price = latest_24k_dealer_buy_price
    return if price.blank?

    (NISAB_PURE_GRAMS * price.to_d).round(2)
  end

  def zakat_due_now
    return BigDecimal("0") unless nisab_met?
    return if zakatable_holdings.any? { |holding| holding.hawl_met && holding.resale_value.nil? }

    zakatable_holdings
      .select(&:hawl_met)
      .sum(BigDecimal("0")) { |holding| holding.zakat_due || BigDecimal("0") }
  end

  def projected_annual_zakat
    return BigDecimal("0") unless nisab_met?
    return if total_resale_value.nil?

    (total_resale_value * ZAKAT_RATE).round(2)
  end

  def self.pure_24k_grams(karat:, amount:)
    quantity = amount.to_d
    grams = karat.to_s == "gold_pound" ? quantity * GoldAsset::GOLD_POUND_GRAMS : quantity
    numerator = GoldAsset::KARAT_NUMERATORS[karat.to_s]
    return BigDecimal("0") if numerator.nil?

    grams * BigDecimal(numerator.to_s) / BigDecimal(GoldAsset::PURE_KARAT.to_s)
  end

  def self.zakat_amount(resale_value)
    return if resale_value.nil?

    (resale_value.to_d * ZAKAT_RATE).round(2)
  end

  private
    def gold_accounts
      # Same sharing boundary as AccountsController: owned or shared with the
      # viewer. Admins are not exempt, so an unshared holding stays hidden.
      user.accessible_accounts
        .where(accountable_type: "GoldAsset", status: "active")
        .includes(:accountable)
        .order(:name)
    end

    def build_holding(account)
      gold_asset = account.accountable
      resale = gold_asset.resale_value
      share = gold_asset.zakatable? ? self.class.zakat_amount(resale) : BigDecimal("0")
      hawl_met = gold_asset.hawl_met?(as_of: as_of)
      due_now = gold_asset.zakatable? && nisab_met_for_holding_math? && hawl_met ? share : BigDecimal("0")
      projected = gold_asset.zakatable? && nisab_met_for_holding_math? ? share : BigDecimal("0")

      Holding.new(
        account: account,
        gold_asset: gold_asset,
        name: account.name,
        karat: gold_asset.karat,
        subtype: gold_asset.subtype,
        weight_grams: gold_asset.weight_grams,
        coin_quantity: gold_asset.coin_quantity,
        pure_24k_grams: gold_asset.pure_24k_grams,
        resale_value: resale,
        exempt: gold_asset.zakat_exempt?,
        hawl_start_date: gold_asset.effective_hawl_start_date,
        hawl_due_date: gold_asset.hawl_due_date,
        hawl_met: hawl_met,
        hawl_days_remaining: gold_asset.hawl_days_remaining(as_of: as_of),
        hawl_days_overdue: gold_asset.hawl_days_overdue(as_of: as_of),
        share_of_zakat: share,
        zakat_due: due_now,
        projected_zakat: projected
      )
    end

    # Nisab is a family total, so holding rows cannot decide it until every
    # zakatable holding has been converted. Compute it from the same accounts.
    def nisab_met_for_holding_math?
      return @nisab_met_for_holding_math if defined?(@nisab_met_for_holding_math)

      total = gold_accounts.sum(BigDecimal("0")) do |account|
        gold_asset = account.accountable
        gold_asset.zakatable? ? gold_asset.pure_24k_grams : BigDecimal("0")
      end
      @nisab_met_for_holding_math = total >= NISAB_PURE_GRAMS
    end
end
