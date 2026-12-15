import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["tier", "panel", "preview"]

  connect() {
    this.update()
  }

  update() {
    const selectedTier = this.tierTargets.find((tier) => tier.checked)?.value
    this.panelTargets.forEach((panel) => { panel.hidden = panel.dataset.tier !== selectedTier })
    this.previewTarget.hidden = !selectedTier
  }
}
