import { Controller } from "@hotwired/stimulus";

// When the resale calculator switches between target total price and
// overprice, replace the amount with the matching derived figure.
export default class extends Controller {
  static targets = ["basis", "amount"];
  static values = {
    paid: Number,
    remaining: Number,
  };

  connect() {
    this.currentBasis = this.basisTarget.value;
  }

  switchBasis() {
    const nextBasis = this.basisTarget.value;
    const amount = Number(this.amountTarget.value);
    if (!Number.isFinite(amount) || nextBasis === this.currentBasis) {
      this.currentBasis = nextBasis;
      return;
    }

    const paidAndRemaining = this.paidValue + this.remainingValue;
    if (this.currentBasis === "target_total_price" && nextBasis === "overprice") {
      this.amountTarget.value = this.format(amount - paidAndRemaining);
    } else if (this.currentBasis === "overprice" && nextBasis === "target_total_price") {
      this.amountTarget.value = this.format(paidAndRemaining + amount);
    }
    this.currentBasis = nextBasis;
  }

  format(value) {
    return Number.isInteger(value) ? String(value) : value.toFixed(2);
  }
}
