# README

This README would normally document whatever steps are necessary to get the
application up and running.

Things you may want to cover:

* Ruby version

* System dependencies

* Configuration

* Database creation

* Database initialization

* How to run the test suite

* Services (job queues, cache servers, search engines, etc.)

* Deployment instructions

* ...

## Managing Superadmins

Use a trusted Rails console in the intended environment (`bin/rails console`).
Verify the account ID, confirmed email and current role before changing access.
For an existing Admin, run the following commands individually.

```ruby
user = User.find_by!(email: "trusted@example.org")
[user.id, user.email, user.confirmed?, user.role]
user.superadmin! # Promote
user.reload.role
```

To demote a Superadmin to Admin, verify the account again and run
`user.admin!`. Both roles pass `admin?`. Only Superadmins pass
`superadmin?`. Web invitations and account edits cannot grant Superadmin.
