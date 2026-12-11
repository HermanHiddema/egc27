// Configure your import map in config/importmap.rb. Read more: https://github.com/rails/importmap-rails
import "@hotwired/turbo-rails"
import "controllers"

// A prefetched basket response cannot consume an invitation, and Turbo may
// otherwise reuse that response on the actual visit.
document.addEventListener("turbo:before-prefetch", (event) => {
  const basketPath = document.querySelector('meta[name="shopping-basket-path"]')?.content
  const link = event.target
  if (basketPath && link.origin === window.location.origin && link.pathname === basketPath) event.preventDefault()
})
