import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static values = { kind: String }

  connect() {
    this.message = this.element.dataset.basketConfirmationMessage || this.element.dataset.turboConfirm
    this.element.dataset.basketConfirmationMessage = this.message
    delete this.element.dataset.turboConfirm
  }

  confirm(event) {
    if (this.confirmed || this.optedOut()) {
      this.confirmed = false
      return
    }

    event.preventDefault()
    const dialog = document.getElementById("basket-confirmation-dialog")
    if (!dialog || dialog.open) return

    const checkbox = dialog.querySelector("#basket-confirmation-opt-out")
    const submitter = event.submitter
    if (checkbox) checkbox.checked = false
    dialog.querySelector("#basket-confirmation-message").textContent = this.message
    dialog.returnValue = ""
    dialog.addEventListener("close", () => {
      if (dialog.returnValue !== "confirm" || !this.element.isConnected) return

      if (checkbox?.checked) {
        try { localStorage.setItem(this.storageKey, "true") } catch (_) { /* Storage may be unavailable. */ }
      }
      this.confirmed = true
      this.element.requestSubmit(submitter || undefined)
    }, { once: true })
    dialog.showModal()
    dialog.querySelector("[autofocus]")?.focus()
  }

  get storageKey() {
    return `admin-draft-confirmation:${this.kindValue}`
  }

  optedOut() {
    if (!this.hasKindValue) return false
    try { return localStorage.getItem(this.storageKey) === "true" } catch (_) { return false }
  }
}
