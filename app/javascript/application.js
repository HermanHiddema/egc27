// Configure your import map in config/importmap.rb. Read more: https://github.com/rails/importmap-rails
import "@hotwired/turbo-rails"
import "controllers"

// Basket and Friends form visits set one-visit prompt state; prefetches must not.
document.addEventListener("turbo:before-prefetch", (event) => {
  const paths = ["shopping-basket-path", "friends-membership-form-path", "donation-form-path"]
    .map((name) => document.querySelector(`meta[name="${name}"]`)?.content)
  const link = event.target
  if (link.origin === window.location.origin && paths.includes(link.pathname)) event.preventDefault()
})

// Browser history can restore a dismissed dialog or a consumed preview without a request.
window.addEventListener("pageshow", (event) => {
  const basketPath = document.querySelector('meta[name="shopping-basket-path"]')?.content
  if (event.persisted && basketPath && window.location.pathname === basketPath) {
    sessionStorage.setItem("restoring-basket", "true")
    window.location.reload()
  } else if (event.persisted && document.querySelector("[data-adjustment-preview]")) {
    window.location.reload()
  }
})

// A reload stays on the current basket visit; a Turbo visit starts a new one.
const basketPath = document.querySelector('meta[name="shopping-basket-path"]')?.content
const restoringBasket = sessionStorage.getItem("restoring-basket") === "true"
sessionStorage.removeItem("restoring-basket")
if (!restoringBasket && basketPath && window.location.pathname === basketPath &&
    performance.getEntriesByType("navigation")[0]?.type === "reload") {
  document.documentElement.dataset.basketReload = "true"
}
document.addEventListener("turbo:before-render", () => {
  delete document.documentElement.dataset.basketReload
})
