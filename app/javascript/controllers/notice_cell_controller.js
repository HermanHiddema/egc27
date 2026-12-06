import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["preview", "ellipsis", "seeAll"]

  updateOverflow(event) {
    if (!event.target.open) return
    const truncated = this.ellipsisTarget.dataset.moreItems === "true" ||
      this.previewTarget.scrollHeight > this.previewTarget.clientHeight
    this.ellipsisTarget.hidden = !truncated
    this.seeAllTarget.hidden = !truncated
  }

  toggle(event) {
    if (event.target.closest("summary, a, button")) return
    const details = this.element.querySelector("details")
    if (details) details.open = !details.open
  }
}
