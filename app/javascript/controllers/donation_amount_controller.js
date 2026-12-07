import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["option", "amount"]

  connect() {
    this.update()
  }

  update() {
    const otherSelected = this.optionTargets.some((option) => option.value === "other" && option.checked)
    this.amountTarget.disabled = !otherSelected
    this.amountTarget.required = otherSelected
  }
}
