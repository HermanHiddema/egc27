import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  collapse() {
    this.element.open = false
    this.element.querySelector("summary").focus()
  }
}
