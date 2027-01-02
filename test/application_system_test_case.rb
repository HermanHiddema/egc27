require "test_helper"
require "capybara/selenium/driver"

# Chrome 158 and later reject the wildcard origin used by Capybara 3.40 when
# resetting storage. Restarting the browser gives the next test a clean profile.
module ChromeStorageReset
  def reset!
    super
  rescue Selenium::WebDriver::Error::InvalidArgumentError => error
    raise unless error.message.include?("* is not a valid URL")

    @browser.quit
    @browser = nil
  end
end

Capybara::Selenium::Driver::ChromeDriver.prepend(ChromeStorageReset)

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [1400, 1400]
end
