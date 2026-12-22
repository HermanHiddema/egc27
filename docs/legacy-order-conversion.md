# Historical Order correction

The former `legacy_orders:convert_to_drafts` task is obsolete and disabled. It moved historical Products and removed Orders, so it must not be used for this correction.

## Maintainer rollout

These commands are instructions for a coordinated manual production rollout; deployment and correction do not happen automatically. Back up the database and retain the reports before starting. Execute Rails commands in the deployed Railway application, for example after connecting with `railway ssh` to the appropriate service and environment. Verify the target environment before running any command.

1. Deploy the version containing the persistent lock, enable it with `bundle exec rails order_correction:enable`, and confirm `bundle exec rails order_correction:status` reports enabled. The lock persists across restarts and applies to all instances; webhooks remain enabled. Keep the lock active throughout inspection.
2. Merge and deploy the completed Simplify Orders feature. Check the lock status again after deployment and ensure migrations have run.
3. Run `bundle exec rails order_correction:backfill` without `APPLY`. This simulates each user's correction inside a rolled-back transaction. Save the output. `bundle exec rails order_correction:preview` provides an additional read-only inventory.
4. Review skipped Orders, provider errors, locked baskets, ticket-only cases and product IDs. Investigate uncertain or active payments using the provider and existing reconciliation facilities; never assume an old payment failed. Review participant status totals and products requiring manual attention. Hostel types have no capacity limit in this application.
5. When satisfied, run `APPLY=1 bundle exec rails order_correction:backfill` and save its output. Apply requires the lock, does not disable it, and can be repeated safely. Do not use the obsolete conversion task.
6. Verify canceled Orders retain their original products and payments. Eligible single Orders with no payment history may instead be converted to draft with their original products. Review draft products and participant statuses, compare counts with the dry-run, and inspect any reported exceptions. Resolve historical cash payments only via the restricted Admin settlement workflow after checking the whole Order and any basket conflicts.
7. Leave unresolved active payments untouched. Once they reach a definitive state, reconcile them and repeat the dry-run and apply steps for remaining eligible Orders. Review newly reported exceptions.
8. Once verification is complete, run `bundle exec rails order_correction:disable` and verify the status. If the task fails or the rollout is interrupted, leave the lock enabled, retain output, investigate and repeat the dry-run; corrections are transactional per user, so previously completed users remain corrected. Do not restore an entire database backup over subsequent webhook updates without a separate recovery plan.

For local verification, use a test database explicitly, for example `RAILS_ENV=test bundle exec rails test test/services/historical_order_correction_runner_test.rb`. Never activate production maintenance mode or execute the correction merely as part of implementation or deployment.
