import { Controller } from "@hotwired/stimulus";

export default class extends Controller {
  static targets = [
    "karat",
    "gramsFields",
    "coinFields",
    "openingDate",
    "purchasePrice",
    "purchasePriceHint",
  ];
  static values = {
    gramPriceLabel: String,
    coinPriceLabel: String,
    gramHint: String,
    coinHint: String,
  };

  connect() {
    this.toggleUnits();
    this.syncOpeningDate();
    this.element.addEventListener("change", this.syncOpeningDate);
  }

  disconnect() {
    this.element.removeEventListener("change", this.syncOpeningDate);
  }

  toggleUnits() {
    const goldPound = this.karatTarget.value === "gold_pound";
    this.gramsFieldsTarget.classList.toggle("hidden", goldPound);
    this.coinFieldsTarget.classList.toggle("hidden", !goldPound);
    this.updatePurchasePriceCopy(goldPound);
  }

  updatePurchasePriceCopy(goldPound) {
    if (this.hasPurchasePriceTarget) {
      const label = this.purchasePriceTarget.querySelector("label");
      if (label) {
        label.textContent = goldPound
          ? this.coinPriceLabelValue
          : this.gramPriceLabelValue;
      }
    }

    if (this.hasPurchasePriceHintTarget) {
      this.purchasePriceHintTarget.textContent = goldPound
        ? this.coinHintValue
        : this.gramHintValue;
    }
  }

  syncOpeningDate = () => {
    const purchaseDate = this.element.querySelector(
      "input[name='account[accountable_attributes][purchase_date]']",
    );
    if (purchaseDate && this.hasOpeningDateTarget) {
      this.openingDateTarget.value = purchaseDate.value;
    }
  };
}
