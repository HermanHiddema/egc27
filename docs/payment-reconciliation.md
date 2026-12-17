# Payment reconciliation

New checkout attempts remain on the draft Order until Mollie confirms payment.
Existing unpaid submitted Orders retain their previous payment flow until the
Ticket 3 data correction; do not assume all submitted Orders are paid.

If the provider reports a successful payment with a different amount, a changed
product snapshot, another successful payment, or another active attempt, the
application marks the payment as requiring reconciliation and locks the basket.
The Order and Payment detail pages identify the case; the Payment page shows the
products and prices captured when the attempt was created. Application logs
include the payment and order IDs and the reason.

A checkout creation timeout can leave an open attempt without a Mollie ID. The
basket stays locked because the request may have reached Mollie. Mollie webhooks
can associate such an attempt using the provider-verified payment metadata.
If no webhook arrives, staff must investigate in Mollie using the Order and
Payment IDs before any further payment is initiated.

For a flagged payment, compare the Mollie payment, its amount and currency, the
saved payment snapshot, the current Order and all attempts. Resolve any money
movement with the payment provider and involve an administrator before changing
records. Do not clear the flag, edit the snapshot or mark the Order paid merely
to unlock checkout. There is no automated reconciliation action in this release;
cases requiring a data correction need a reviewed, audited intervention.
