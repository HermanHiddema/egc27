require "application_system_test_case"

class MobileHomeHeaderTest < ApplicationSystemTestCase
  include Warden::Test::Helpers

  setup do
    @previous_friends_enabled = ENV["FRIENDS_ENABLED"]
    ENV["FRIENDS_ENABLED"] = "true"
    Warden.test_mode!
  end

  teardown do
    Warden.test_reset!
    @previous_friends_enabled ? ENV["FRIENDS_ENABLED"] = @previous_friends_enabled : ENV.delete("FRIENDS_ENABLED")
  end

  test "portrait header uses compact branding and a right-aligned row of equal-sized actions" do
    page.current_window.resize_to(390, 844)
    visit root_path
    page.driver.browser.manage.delete_all_cookies
    visit root_path
    assert_no_selector "img[alt='EGC 2027 mascot']", visible: true
    assert_link "Register As Participant"
    assert_selector "h2", text: /recently registered/i
    assert_selector ".header-mobile-event-info", text: "European Go Congress 2027"
    assert_selector ".header-mobile-event-info", text: "The Netherlands, 24 July - 7 August"

    geometry = page.evaluate_script(<<~JS)
      (() => {
        const box = (selector) => document.querySelector(selector).getBoundingClientRect().toJSON();
        return {
          brand: box('.header-brand'), logo: box('.header-brand img'), dates: box('.header-mobile-event-info'),
          actions: box('.header-actions'), donate: box('.header-actions a[href="/friends#donations"]'),
          register: box('.header-actions a[href="/participants/new"]'), signIn: box('.header-actions a[href="/users/sign_in"]')
        };
      })()
    JS
    assert_in_delta 52, geometry["logo"]["height"], 1
    assert_operator geometry["dates"]["left"], :>=, geometry["logo"]["right"]
    assert_operator geometry["actions"]["top"], :>=, geometry["brand"]["bottom"]
    assert_in_delta geometry["donate"]["top"], geometry["signIn"]["top"], 1
    assert_in_delta geometry["register"]["height"], geometry["signIn"]["height"], 1
    assert_in_delta geometry["actions"]["right"], geometry["signIn"]["right"], 1
  end

  test "mobile homepage orders its sections and shows only the latest news item" do
    sponsors(:one).logo.attach(Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/main-image.png"), "image/png"))
    page.current_window.resize_to(390, 844)
    visit root_path

    assert_selector ".home-notices"
    assert_selector ".home-register", count: 1
    assert_selector ".home-news .card", count: 1
    assert_selector ".home-recent-participants"
    assert_selector ".home-sponsors"
    positions = page.evaluate_script(<<~JS)
      ['.home-notices', '.home-register', '.home-news', '.home-recent-participants', '.home-sponsors']
        .map((selector) => document.querySelector(selector).getBoundingClientRect().top)
    JS
    assert_equal positions.sort, positions
    assert_equal positions.uniq, positions

    page.current_window.resize_to(1400, 900)
    assert_selector ".home-news .card", count: 2
  end

  test "portrait header keeps a long user name within the action row" do
    page.current_window.resize_to(320, 700)
    user = users(:one)
    user.update!(full_name: "A very long participant name that needs truncation in the header")
    login_as user, scope: :user
    visit root_path
    geometry = page.evaluate_script(<<~JS)
      (() => {
        const actions = document.querySelector('.header-actions').getBoundingClientRect();
        const button = document.querySelector('.header-action-user').getBoundingClientRect();
        const name = document.querySelector('.header-user-name');
        return { actionsLeft: actions.left, actionsRight: actions.right, buttonLeft: button.left,
          buttonRight: button.right, truncated: name.scrollWidth > name.clientWidth };
      })()
    JS
    assert_operator geometry["buttonLeft"], :>=, geometry["actionsLeft"]
    assert_operator geometry["buttonRight"], :<=, geometry["actionsRight"] + 1
    assert geometry["truncated"]
  end

  test "landscape keeps the compact logo and desktop shows the mascot" do
    page.current_window.resize_to(844, 390)
    visit root_path
    assert_no_selector "img[alt='EGC 2027 mascot']", visible: true
    assert_in_delta 52, page.evaluate_script("document.querySelector('.header-brand img').getBoundingClientRect().height"), 1
    page.current_window.resize_to(1400, 900)
    assert_selector "img[alt='EGC 2027 mascot']", visible: true
  end
end
