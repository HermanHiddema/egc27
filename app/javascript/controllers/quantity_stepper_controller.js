import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["input", "button"]

  connect() {
    this.element.classList.add("has-quantity-buttons")
    this.buttonTargets.forEach((button) => { button.hidden = false })
  }

  disconnect() {
    this.element.classList.remove("has-quantity-buttons")
    this.buttonTargets.forEach((button) => { button.hidden = true })
  }

  step(event) {
    const input = this.inputTarget
    const previousValue = input.value
    if (event.currentTarget.dataset.quantityStep === "up") input.stepUp()
    else input.stepDown()
    if (input.value !== previousValue) input.dispatchEvent(new Event("input", { bubbles: true }))
  }
}
