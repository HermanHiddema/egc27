import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["dialog"]

  connect() {
    if (document.documentElement.dataset.basketReload === "true") return

    this.previousFocus = document.activeElement
    this.dialogTarget.showModal()
  }

  cancel(event) {
    event.preventDefault()
    this.dismiss()
  }

  backdrop(event) {
    if (event.target === this.dialogTarget) this.dismiss()
  }

  dismiss() {
    if (this.dialogTarget.querySelector("[name=opt_out]").checked) {
      this.dialogTarget.querySelector("form").requestSubmit()
    } else {
      this.dialogTarget.close()
      this.previousFocus?.focus()
    }
  }

  beforeCache() {
    this.element.remove()
  }
}
