import { Controller } from "@hotwired/stimulus";

export default class extends Controller {
  static targets = ["karat", "gramsFields", "coinFields", "openingDate"];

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
