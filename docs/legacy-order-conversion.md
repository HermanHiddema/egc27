# Legacy order conversion

## Participant status rollout dependency

The provisional-ticket participant status rules in Simplify Orders 2 must not be deployed to production before the historical correction in Ticket 3 is ready. Coordinate deployment and backfill under a temporary registration and checkout write restriction, or provide equivalent compatibility for historical registrations. Submitted historical Orders with unresolved, snapshot-less Mollie payments remain provisionally eligible until those payments are reconciled; do not cancel those Orders while their payments may still succeed.

## Running the existing conversion

Run migrations before using this one-off task. It does not run during deployment or startup. Take and verify a database backup, and run during a quiet maintenance window to avoid concurrent checkout and basket edits. The task commits each user's conversion separately; if it fails, review the error and rerun the dry run before continuing.

The original migration `20261106120000_introduce_orders_and_participant_tickets` made one order and one product per registration, copying the registration creation time to both. The migration entered main in commit `6d632a1f8d43730395b4ffcfa0177e967b8296f8` on 8 November 2026 at 17:46:25 Amsterdam time (16:46:25 UTC). Since deployment followed that commit, the task uses its commit timestamp as an exclusive cutoff: only records created before that instant are considered. It only converts participant ticket Orders and also requires matching item timestamps, a single product, consistent ownership, no payments, no cancellation, and no order, product, or item audit versions. Legacy hostel booking Orders are excluded: their booking form already required a commitment to pay. Hostel bookings already in an existing draft are preserved. Review every proposed and skipped order, especially conflicts and records with historical changes, before applying. The task deliberately leaves ambiguous orders for manual review.

Locally, or in a Railway shell connected to the intended service and database, run:

```sh
bundle exec rails legacy_orders:convert_to_drafts
```

This is a dry run. Save and review its per-user draft/source order IDs, skipped reasons, and totals. A line such as `User 10: convert Order 9 to draft; merge source Orders: none; legacy products: 1` means Order 9 would become the draft and no other Orders would be merged. When an existing basket is reused, the line says `reuse draft Order` and lists the source Orders whose Products would be moved. User IDs appear in the Admin Users overview (select All roles to include regular users). No data changes are made. To apply the reviewed conversion, using the same environment:

```sh
APPLY=1 bundle exec rails legacy_orders:convert_to_drafts
```

Run the dry run again afterward to review remaining skipped records. Repeated application does not reconvert drafts. Converted source orders without audit history are deleted only after their existing products are moved; the products and their items retain their IDs and stored prices. The order total is calculated from those products. Existing basket display and checkout repricing can update prices when a user visits or submits the basket.
