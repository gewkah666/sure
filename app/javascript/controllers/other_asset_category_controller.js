import { Controller } from "@hotwired/stimulus";

// Show only the metadata fields that belong to the selected item category.
// Hidden groups are also disabled so their inputs are not submitted and do
// not overwrite another category's stored keys.
export default class extends Controller {
  static targets = ["fields"];
  static values = { selected: String };

  connect() {
    this.show();
  }

  change(event) {
    this.selectedValue = event.target.value;
    this.show();
  }

  show() {
    this.fieldsTargets.forEach((el) => {
      const match = el.dataset.category === this.selectedValue;
      el.classList.toggle("hidden", !match);
      el.querySelectorAll("input, select, textarea").forEach((input) => {
        input.disabled = !match;
      });
    });
  }
}
