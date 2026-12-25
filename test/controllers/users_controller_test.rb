require "test_helper"

class UsersControllerTest < ActionDispatch::IntegrationTest
  def listed_emails
    css_select("tbody tr td:nth-child(2)").map { |cell| cell.text.strip }
  end

  test "index shows only admins and editors by default" do
    sign_in users(:admin)
    get users_path

    assert_response :success
    emails = listed_emails
    assert_includes emails, users(:admin).email
    assert_includes emails, users(:editor).email
    assert_not_includes emails, users(:one).email
    assert_not_includes emails, users(:two).email
  end

  test "index can filter by a specific role" do
    sign_in users(:admin)
    get users_path(role: "regular")

    assert_response :success
    emails = listed_emails
    assert_includes emails, users(:one).email
    assert_includes emails, users(:two).email
    assert_not_includes emails, users(:admin).email
    assert_not_includes emails, users(:editor).email
  end

  test "Admins includes superadmins and role sorting preserves the filter" do
    users(:one).superadmin!
    sign_in users(:admin)
    get users_path(role: "admin")
    assert_equal [users(:admin).email, users(:one).email].sort, listed_emails

    get css_select("thead a").first["href"]
    assert_equal [users(:admin).email, users(:one).email], listed_emails
    assert_select "th[aria-sort='ascending']"
    assert_select "input[name='role_sort'][value='asc']"

    get css_select("thead a").first["href"]
    assert_equal [users(:one).email, users(:admin).email], listed_emails
    assert_select "th[aria-sort='descending']"

    get users_path(role: "superadmin")
    assert_equal [users(:one).email], listed_emails
  end

  test "index can show all roles" do
    sign_in users(:admin)
    get users_path(role: "all")

    assert_response :success
    emails = listed_emails
    assert_includes emails, users(:admin).email
    assert_includes emails, users(:editor).email
    assert_includes emails, users(:one).email
    assert_includes emails, users(:two).email
  end

  test "index ignores an unknown role filter and shows staff" do
    sign_in users(:admin)
    get users_path(role: "bogus")

    assert_response :success
    emails = listed_emails
    assert_includes emails, users(:admin).email
    assert_includes emails, users(:editor).email
    assert_not_includes emails, users(:one).email
  end

  test "admin edit page labels password confirmation clearly" do
    sign_in users(:admin)

    get edit_user_path(users(:one))

    assert_response :success
    assert_select "label[for='user_password_confirmation']", text: "New password confirmation"
  end
test "index shows user IDs alongside the matching accounts" do
  sign_in users(:admin)
  get users_path(role: "all")

  assert_response :success
  assert_select "thead th", text: "User ID"
  assert_select "tbody tr" do |rows|
    row = rows.find { |item| item.text.include?(users(:one).email) }
    assert_not_nil row
    assert_equal users(:one).id.to_s, row.css("td")[3].text.strip
  end
end
end
