import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static values = { url: String }

  navigate(event) {
    if (event.target.closest("a, button, input, select, textarea, details, summary, [data-notice-cell]")) return

    window.location.assign(this.urlValue)
  }
}
