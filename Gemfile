source "https://rubygems.org"

# Bundle edge Rails instead: gem "rails", github: "rails/rails", branch: "main"
gem "rails", "~> 8.1.4", ">= 8.1.4.1"
# The modern asset pipeline for Rails [https://github.com/rails/propshaft]
gem "propshaft"
# Use PostgreSQL as the database for Active Record
gem "pg", ">= 1.7.1"
# Use the Puma web server [https://github.com/puma/puma]
gem "puma", ">= 8.2.0"
# Use JavaScript with ESM import maps [https://github.com/rails/importmap-rails]
gem "importmap-rails"
# Hotwire's SPA-like page accelerator [https://turbo.hotwired.dev]
gem "turbo-rails"
# Hotwire's modest JavaScript framework [https://stimulus.hotwired.dev]
gem "stimulus-rails"
# Build JSON APIs with ease [https://github.com/rails/jbuilder]
gem "jbuilder"
# Tailwind CSS framework
gem "tailwindcss-rails"

# Authentication framework
gem "devise"
gem "devise-passwordless"
gem "mailgun-ruby"

# Payment processing via Mollie
gem "mollie-api-ruby"

# Throttle and block abusive requests [https://github.com/rack/rack-attack]
gem "rack-attack"

# Full-text search across models [https://github.com/Casecommons/pg_search]
gem "pg_search"

# Use Active Model has_secure_password [https://guides.rubyonrails.org/active_model_basics.html#securepassword]
gem "bcrypt", "~> 3.1.7"

# Windows does not include zoneinfo files, so bundle the tzinfo-data gem
gem "tzinfo-data", platforms: %i[ windows jruby ]

# Use the database-backed adapters for Rails.cache, Active Job, and Action Cable
gem "solid_cache"
gem "solid_queue"
gem "solid_cable"

# Reduces boot times through caching; required in config/boot.rb
gem "bootsnap", ">= 1.27.1", require: false

# Deploy this application anywhere as a Docker container [https://kamal-deploy.org]
gem "kamal", require: false
gem "net-ssh", ">= 7.3.6"

# Add HTTP asset caching/compression and X-Sendfile acceleration to Puma [https://github.com/basecamp/thruster/]
gem "thruster", require: false

# Use Active Storage variants [https://guides.rubyonrails.org/active_storage_overview.html#transforming-images]
gem "image_processing", "~> 2.3"
# Requires the libvips system package on non-Docker setups.
gem "ruby-vips", ">= 2.1"

# Use AWS S3 for Active Storage in production (Railway S3-compatible bucket)
gem "aws-sdk-s3", require: false

# Minimum versions for indirect dependencies
gem "io-console", ">= 0.9.6", require: false
gem "prism", ">= 2.3.0", require: false
gem "rbs", ">= 4.3.0", require: false
gem "reline", ">= 0.8.0", require: false
gem "action_text-trix", ">=2.1.20", require: false
gem "rubyzip", ">=3.9.0", require: false
gem "nokogiri", ">=1.19.8", require: false
gem "msgpack", ">=1.8.8", require: false
gem "erb", ">= 6.1.0", require: false

group :development, :test do
  # See https://guides.rubyonrails.org/debugging_rails_applications.html#debugging-with-the-debug-gem
  gem "debug", ">=1.11.2", platforms: %i[ mri windows ], require: "debug/prelude"

  # Audits gems for known security defects (use config/bundler-audit.yml to ignore issues)
  gem "bundler-audit", require: false

  # Static analysis for security vulnerabilities [https://brakemanscanner.org/]
  gem "brakeman", require: false

  # Omakase Ruby styling [https://github.com/rails/rubocop-rails-omakase/]
  gem "rubocop-rails-omakase", require: false

  # Keep db/schema.rb columns sorted alphabetically [https://github.com/denkungsart/alphabetical_schema]
  gem "alphabetical_schema"
end

group :development do
  # Annotate models with database schema info [https://github.com/drwl/annotaterb]
  gem "annotaterb", require: false

  # Use console on exceptions pages [https://github.com/rails/web-console]
  gem "web-console"

  # Preview sent emails in the browser during development
  gem "letter_opener"
  gem "letter_opener_web"

  # Speed up development by automatically reloading the browser when files change
  gem "hotwire-livereload"
end

group :test do
  # Use system testing [https://guides.rubyonrails.org/testing.html#system-testing]
  gem "capybara"
  gem "selenium-webdriver", ">= 4.55.0"
end

gem "paper_trail", "~> 17.0"
gem "crass", ">= 1.0.10"
