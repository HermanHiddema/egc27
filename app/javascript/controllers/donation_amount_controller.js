import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["option", "amount"]

  connect() {
    this.lastValidAmount = /^[0-9]*$/.test(this.amountTarget.value) ? this.amountTarget.value : ""
    this.update()
  }

  filterAmount() {
    if (/^[0-9]*$/.test(this.amountTarget.value)) {
      this.lastValidAmount = this.amountTarget.value
    } else {
      this.amountTarget.value = this.lastValidAmount
    }
  }

  validate(event) {
    if (!this.amountTarget.disabled && this.amountTarget.value && !/^[0-9]*[1-9][0-9]*$/.test(this.amountTarget.value)) {
      this.amountTarget.setCustomValidity("Enter a positive whole euro amount.")
      this.amountTarget.reportValidity()
      this.amountTarget.setCustomValidity("")
      event.preventDefault()
    }
  }

  update() {
    const otherSelected = this.optionTargets.some((option) => option.value === "other" && option.checked)
    this.amountTarget.disabled = !otherSelected
    this.amountTarget.required = otherSelected
  }
}
