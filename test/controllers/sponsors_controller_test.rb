require "test_helper"

class SponsorsControllerTest < ActionDispatch::IntegrationTest
  def image_upload
    Rack::Test::UploadedFile.new(Rails.root.join("test/fixtures/files/main-image.png"), "image/png")
  end

  test "sponsors overview is publicly accessible without signing in" do
    get sponsors_path

    assert_response :success
    assert_select "h1", text: "Our Sponsors"
    assert_includes response.body, "The organizations and people that make this event possible"
  end

  test "sponsors overview lists each sponsor with description and links" do
    sponsor = sponsors(:one)
    sponsor.update!(social_media_links: sponsor.social_media_links.merge("mastodon" => "https://mastodon.social/@example"))

    get sponsors_path

    assert_response :success
    assert_select "h2", text: sponsor.name
    assert_select "p", text: sponsor.description
    assert_select "a[href=?]", sponsor.website
    sponsor.social_media_links.each_value do |url|
      assert_select "a[href=?]", url
    end
    assert_select "a", text: "Mastodon"
  end

  test "sponsors overview renders a responsive tile grid with logos consistently above content" do
    sponsors(:one).logo.attach(image_upload)
    sponsors(:two).logo.attach(image_upload)

    get sponsors_path

    assert_response :success
    assert_select "div.grid.grid-cols-1.sm\\:grid-cols-2.lg\\:grid-cols-3.xl\\:grid-cols-4"
    assert_select "img[alt=?]", "#{sponsors(:one).name} logo"
    assert_select "img[alt=?]", "#{sponsors(:two).name} logo"
    assert_select "article > div.h-40", count: 2
  end

  test "sponsor tile links to its website and social links stay independently clickable" do
    sponsor = sponsors(:one)

    get sponsors_path

    assert_response :success
    assert_select "article > a[href=?][aria-label=?]", sponsor.website, "Visit #{sponsor.name} website"
    sponsor.social_media_links.each do |platform, url|
      label = Sponsor::SOCIAL_MEDIA_PLATFORMS.fetch(platform.to_s)
      assert_select "a[href=?][aria-label=?]", url, "#{sponsor.name} on #{label}"
    end
  end

  test "sponsors overview hides admin controls from anonymous visitors" do
    get sponsors_path

    assert_response :success
    assert_select "a[href=?]", new_sponsor_path, count: 0
    assert_select "a[href=?]", edit_sponsor_path(sponsors(:one)), count: 0
  end

  test "sponsors overview shows admin controls to admins" do
    sign_in users(:admin)
    get sponsors_path

    assert_response :success
    assert_select "a[href=?]", new_sponsor_path, text: "New Sponsor"
    assert_select "a[href=?]", edit_sponsor_path(sponsors(:one)), text: "Edit"
  end
end
