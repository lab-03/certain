import { Controller } from "@hotwired/stimulus";

const KARAT_NUMERATORS = {
  "24k": 24,
  "21k": 21,
  "18k": 18,
  gold_pound: 21,
};

export default class extends Controller {
  static targets = [
    "karat",
    "amount",
    "price",
    "amountLabel",
    "priceLabel",
    "pureResult",
    "nisabResult",
    "zakatResult",
  ];
  static values = {
    nisabGrams: String,
    zakatRate: String,
    goldPoundGrams: String,
    prices: Object,
    nisabMetLabel: String,
    nisabNotMetLabel: String,
    belowNisabZakatLabel: String,
    unavailableLabel: String,
    gramsLabel: String,
    coinsLabel: String,
    gramPriceLabel: String,
    coinPriceLabel: String,
    gramsResult: String,
  };

  connect() {
    this.recalculate();
  }

  karatChanged() {
    const goldPound = this.karatTarget.value === "gold_pound";
    this.amountLabelTarget.textContent = goldPound
      ? this.coinsLabelValue
      : this.gramsLabelValue;
    this.priceLabelTarget.textContent = goldPound
      ? this.coinPriceLabelValue
      : this.gramPriceLabelValue;

    const livePrice = this.pricesValue[this.karatTarget.value];
    if (livePrice) {
      this.priceTarget.value = livePrice;
    }

    this.recalculate();
  }

  recalculate() {
    const karat = this.karatTarget.value;
    const amount = this.nonNegative(this.parseNumber(this.amountTarget.value));
    const price = this.parseNumber(this.priceTarget.value);
    const safePrice = price === null ? null : this.nonNegative(price);
    const pureGrams = this.pure24kGrams(karat, amount);
    const nisabMet = pureGrams >= Number.parseFloat(this.nisabGramsValue);

    this.pureResultTarget.textContent = this.gramsResultValue.replace(
      "__GRAMS__",
      this.formatGrams(pureGrams),
    );
    this.nisabResultTarget.textContent = nisabMet
      ? this.nisabMetLabelValue
      : this.nisabNotMetLabelValue;

    if (!nisabMet) {
      this.zakatResultTarget.textContent = this.belowNisabZakatLabelValue;
      return;
    }

    if (safePrice === null) {
      this.zakatResultTarget.textContent = this.unavailableLabelValue;
      return;
    }

    const zakat = amount * safePrice * Number.parseFloat(this.zakatRateValue);
    this.zakatResultTarget.textContent = this.formatEgp(zakat);
  }

  nonNegative(value) {
    if (value === null || value < 0) return 0;
    return value;
  }

  pure24kGrams(karat, amount) {
    const numerator = KARAT_NUMERATORS[karat];
    if (!numerator) return 0;

    const grams =
      karat === "gold_pound"
        ? amount * Number.parseFloat(this.goldPoundGramsValue)
        : amount;
    return (grams * numerator) / 24;
  }

  parseNumber(value) {
    if (value === "" || value === null || value === undefined) return null;

    const parsed = Number.parseFloat(value);
    return Number.isFinite(parsed) ? parsed : null;
  }

  formatGrams(value) {
    return new Intl.NumberFormat(undefined, {
      maximumFractionDigits: 4,
    }).format(value);
  }

  formatEgp(value) {
    try {
      return new Intl.NumberFormat(undefined, {
        style: "currency",
        currency: "EGP",
        minimumFractionDigits: 2,
        maximumFractionDigits: 2,
      }).format(value);
    } catch {
      return `EGP ${value.toFixed(2)}`;
    }
  }
}
