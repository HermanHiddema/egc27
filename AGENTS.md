# AI Instructions for egc27

This file defines project-specific guidance for AI coding agents working in this repository.

## Core Principles
- Prefer standard Rails conventions over custom patterns.
- Keep changes small, readable, and easy to review.
- Preserve existing architecture and visual style unless explicitly asked to redesign.
- Never make destructive git changes unless explicitly requested.

## Stack and Architecture
- Rails 8.1 app with Hotwire (Turbo + Stimulus), importmap, and Tailwind.
- PostgreSQL database across environments.
- Authentication via Devise.
- Controllers inherit from `ApplicationController`.

## Implementation Best Practices
- Use strong params for all controller writes.
- Add model validations for required fields and data format constraints.
- Keep business rules in models/services, not in views.
- Prefer service objects for external API integrations.
- For date input/output, use European format expectations (day before month) where requested.
- For participant country storage, keep ISO 3166-1 alpha-2 code semantics.

## Frontend Best Practices
- Use Stimulus controllers for client-side behavior.
- Keep form behavior accessible and resilient (keyboard and mouse friendly).
- Avoid adding heavy dependencies when native browser APIs are sufficient.
- Keep class naming and UI patterns consistent with existing forms.

## Testing and Verification
- Add or update tests whenever behavior changes.
- Prioritize model and controller tests for business logic and params.
- Run focused tests for changed areas before broader test suites when possible.
- Always run `bin/rubocop --autocorrect` before committing any changes.

## Safety and Data Integrity
- Do not silently change persisted data semantics.
- If data format changes are required, include migration and model normalization.
- After adding or changing a DB migration (and after adding model tests or fixtures), run `bundle exec annotaterb models` and commit the refreshed schema annotations in models, tests, and fixtures. `db:migrate` only auto-annotates files that already exist at that moment.
- Validate external API payloads defensively.

## Bot Protection (Cloudflare Turnstile + Rack::Attack)
- Every publicly available form that accepts anonymous submissions must have BOTH layers of protection:
  1. Cloudflare Turnstile in the view (`render "shared/turnstile_widget"`) verified server-side via the `TurnstileVerifiable` concern (`before_action :verify_turnstile` on the submit action).
  2. Rack::Attack throttling for the submit path in `config/initializers/rack_attack.rb` (throttle by IP, and by email where the form accepts an email address).
- This currently covers: newsletter subscription, participant registration, magic-link sign-in, password sign-in (login), forgot-password, and resend-confirmation forms.
- When a public form maps to a Devise controller, add Turnstile by subclassing the Devise controller under `app/controllers/users/`, including `TurnstileVerifiable`, and wiring it through `devise_for ... controllers:`. For the sign-in (sessions) controller use `prepend_before_action :verify_turnstile` so the check runs before Devise's own authentication filters — otherwise Warden authenticates and persists the session before the check can halt the request.
- Add both protections to any new public form by default.

## Preference Update Rule (Important)
When the user expresses a new coding/UI/process preference in chat:
1. Apply the preference to the current task immediately.
2. Update this file (`AGENTS.md`) in the same work session so future agent runs follow it.
3. Keep the preference phrasing concise and actionable.
4. If a new preference conflicts with an existing one, replace the old rule and note the new default.

## Current User Preferences Captured
- Keep new Orders in draft until a full Payment succeeds; lock baskets during active payments and preserve unsuccessful attempts and their product snapshots.
- Allow participant registration and Visitor-to-Player conversion during an active basket payment; defer automatic tickets until the basket can be edited.
- In the locked User basket, explain that a saved participant can be paid for after the current Order payment completes.
- In a locked User basket, link to Mollie's payment-status explanation and offer the Mollie checkout when the payment is open.
- Explain when an Admin cannot edit a draft because payment is underway; explain missing checkout links in development without assuming an uncertain real payment was simulated.
- Show clear unknown-email feedback on the forgot-password form; account enumeration is accepted for this flow.
- Keep participant date UX aligned with European day-before-month expectations.
- Keep portrait payment price tables compact enough for Euro amounts; show only the pass type in the participant payment summary, right-aligned.
- In mobile payment price tables, place each price-period “i” on its own right-aligned second header line.
- In portrait, shorten the participant details return link to “Back”, stack it with Edit, and stack admin Edit/Delete actions vertically.
- Use full strength labels: `kyu`, `dan`, `dan pro`.
- Show stronger playing strengths first.
- Country selector should support autocomplete with ISO alpha-2 semantics.
- Taiwan display name: `Chinese Taipei (Taiwan)`.
- Prefer standard Rails resource/controller naming; avoid custom controller names like `*ManagementController`.
- In the top bar, keep Donate and Register now CTAs green while reusing btn-primary for size and shape.
- Keep the User menu button on one line by truncating long names, and remove “now” from Register now before truncating the User name when the header is crowded.
- Mark mandatory form fields with a trailing asterisk in the label (e.g. `Email *`) consistently across all forms.
- On mobile, keep search as a top-level item in the menu bar, place the hamburger icon on the left, and make only the left half of the bar toggle the navigation panel.
- Cloudflare Turnstile is required on all publicly available submission forms, including Devise auth forms (login, forgot password, resend confirmation). Every public form must ALSO have Rack::Attack backend throttling (by IP, and by email where applicable). The two protections are complementary, not alternatives.
- For confirmation-email resends tied to a known record (e.g. a participant), use a backend route keyed by the record UUID rather than asking for or rendering the email address. Confirmation-link error forms may display the account email.
- Keep TinyMCE HTML sanitization liberal for stylistic formatting (colors, alignment, and border styling), while still blocking script/event-handler XSS vectors.
- When a signed-in (confirmed) user registers another participant, the email is pre-filled/locked to their own address; validate it matches, then confirm the participant immediately without sending a confirmation email and route straight to the next step (payment for players, participant page for visitors).
- When migrating participant confirmation to users, treat confirmation on either record as confirmed for both instead of blocking on mismatched statuses.
- In the participant Contact Information card, show the guest email explanation and existing-account warning full width below the field row.
- On phones, make the tournament schedule selectable by day and show a readable selected-day agenda; keep weekly calendar columns horizontally navigable.
- On mobile, only the blue menu/search bar stays sticky; keep the red brand header compact, with smaller buttons and logo in portrait.
- In the mobile header, use a small logo; in portrait show “European Go Congress 2027” and “The Netherlands, 24 July - 7 August” beside it, with right-aligned action buttons below. Retain the compact landscape layout.
- Make date selection update the schedule directly without a separate submit button, and show event category colors in mobile agendas.
- Show the Fun Go explanation at the bottom of the desktop tournament schedule and in mobile agendas only on dates that include a Fun Go event; use a contextual “Back to events” link when editing calendar events.
- Keep the month calendar page removed; use the tournament schedule and day/week/list views instead.
- Reduce mobile page spacing above content and before the footer; keep the footer compact with a social row and responsive footer-link rows.
- In portrait mobile footer, put Privacy, Copyright, FAQ, and Contact on the top row; place Terms and Conditions alone on the second row, left-aligned with Privacy and kept on one line.
- Use lighter category-tinted backgrounds on mobile event tiles to improve event title and time readability.
- On the portrait My registrations page, use a compact plus button beside the title for registering another participant.
- In hostel bookings, show `Beds` (not `Guests`) in totals; in price calculation lines use the short labels `mixed dorm bed` / `female dorm bed` (full labels elsewhere) and keep each line on one row.
- In hostel booking forms, provide large, accessible increment and decrement buttons for room, bed, and breakfast quantities.
- Treat hostel accommodation as available for all room and bed types; the application does not enforce capacity limits.
- Reprice hostel booking Products using the current HostelPricing tier when reviewing, checking out, or retrying an Order; pending Mollie attempts protect stored prices.
- Label the action that adds a provisional hostel booking to the basket “Book”; commitment to pay happens at basket checkout.
- Use `/newsletter` as the newsletter overview, with subscription in a modal; show editor/admin draft newsletters above sent issues and place Create newsletter above Subscribe.
- Make sent newsletter tiles fully clickable and include the count-confirmed Send action in both the editor and preview.
- Set newsletter email templates to a 1200px desktop maximum width and stack layout table cells on narrow screens.
- Require an email domain suffix without checking it against a list of valid extensions.
- Group admin overview links into themed cards for site content, financial matters, site structure, people, and communication; place hostel bookings under people.
- Preserve the originating article overview or article page for Back and Cancel links when viewing or editing news articles.

- Use `Order.has_many :products` for multiple Products per Order; do not add a duplicate singular product association.
- Visitors do not require participant tickets, products, or orders; preserve existing payment history when participant type changes.
- Store attendance periods on participants, including visitors; participant tickets belong to players and have a price.
- Keep the congress ticket price current until a payment attempt starts; replacement attempts use the current price tier.
- Keep successful payments paid after refunds or chargebacks; their orders remain closed and any new payment requires a new order.
- In admin financial overviews, keep payer/user columns compact with linked names, provide sortable headers and status filters where relevant, and format dates as `dd/mm/yyyy HH:MM`.
- In Admin Payments date sorting, use the displayed payment date first, then the full Payment `created_at` timestamp, then Payment ID.
- Show the Admin Orders status filter as a collapsible checkbox menu; apply multiple selections with an explicit Filter button and collapse it after submission.
- In My Participants, show each participant ticket's Order payment status with the shared status colors, and label Visitors in green.
- Route participant ticket payments through their Order; show pending Order links instead of a duplicate Pay action, and use green/gray/red/blue indicators for paid/pending/failed/awaiting Order statuses.
- Keep submitted Order summaries within the available row width by truncating long Product descriptions with ellipses, and sort Products by type then addition order in Order lists and details.
- Label a cancelled Order “Order canceled” to distinguish it from a cancelled Payment.
- In the admin Payments overview, list all Payment statuses; sort Date, Order ID, Amount, and Payer; filter by Method; link Payment and Order IDs to their admin detail pages.
- Show the shopping basket icon and Product count beside the User menu on desktop and left of search in the mobile menu bar; use “Add <product>” for empty sections and “Add another <product>” for populated sections, with lower-case product display names. In basket rows, right-align prices and use accessible icon-only Edit/Remove actions. Show ticket discounts and use singular “breakfast” when the count is one; place the destructive empty-basket button at the bottom right.
- In basket participant ticket edit forms, clearly outline editable text fields and dropdowns, and make the entire dropdown clickable to open it.
- Keep the basket checkout button label centered and allow it to wrap within the button on narrow screens.
- Keep the mobile basket count badge clear of the top edge of the menu bar.
- After a new participant confirms their email and sets or skips a password, take them to their shopping basket when it contains a participant ticket.
- In the Admin Add payment form, display the full Order amount without an editable field, keep the form on an opaque background, and omit the payment receipt explanation.
- Hide Add payment for Orders with an active payment; in the Admin Orders overview, use matching compact buttons for Add payment and Cancel order.
- In the Admin Add payment Order summary, place a divider below the products and above the total; reject future manual payment dates with a clear error.
- Reuse shared Shopping Basket partials and participant forms for Admin Orders; place a searchable owner selector at the top right, and confirm owner changes before clearing products. New Admin-registered participants belong to the selected Order owner (superseding the earlier Admin-owned default).
- Use autocomplete dropdowns for Admin participant selection. All participant tickets must belong to participants owned by the Order's User, including Admin-created Orders (superseding the temporary Admin-owned exception). When selecting another user's participant, offer Change owner (add the ticket and return to the basket) or Cancel (return to participant selection); do not offer Keep owner.
- Make Admin owner selection a typable dropdown with a blank filter on opening and immediate saving on selection; title the shared Admin basket "Create order (Admin)" and show the Order ID when present. For existing unpaid tickets, advise paying or canceling the linked Orders while keeping the current basket open.
- Explain draft conflicts as "<user name> already has a draft order. This order needs to be completed before a new order in their name can be processed." and link that Order in the same message. Offer Admin draft deletion from the basket, Order details and draft overview, including empty drafts.
- Do not persist empty User draft Orders when viewing or prefetching the basket or participant selection; create drafts when adding Products, and do not automatically replace submitted Orders.
- When Admins follow an unpaid-ticket Order link from a draft basket, return to that draft's participant selection after canceling the unpaid Order or deleting its draft.
- Exclude participants already in the current Admin draft from participant autocomplete; repeated additions should explain they are already in this basket without a conflicting unpaid-Order warning.
- For Admin Order cancellation, show the Order ID and nonzero counts of participant tickets and hostel bookings, explain that participant registrations are kept, and label the choices “OK” and “Do not cancel”.
- Display all date selectors in dd/mm/yyyy format, including date-time forms and date dropdowns; keep calendar selection available and submit unambiguous dates.
- In Admin Orders, label the draft section “Orders still in draft”, group filters within “Submitted Orders”, and preserve sorting and status filters when returning from Order details.
- On the Admin Orders overview, show Orders still in draft as a collapsed disclosure with the same heading size as Deleted draft Orders.

- Derive Player status from valid paid tickets, provisional tickets and User confirmation; without either ticket the status is canceled. Visitors do not require tickets. Allow canceled as the sole Admin override, independent of financial records.
- Keep snapshot-less, active Mollie payments on legacy submitted Orders provisional for Participant status until reconciliation and the Ticket 3 backfill are complete.
- Label participant status columns “Participant status”; shorten “Participation canceled” to “Canceled”, and place participant actions on the detail page.
- Show the effective participant status with the shared colored badge on the Admin participant edit form.
- In Admin participants, use a collapsible checkbox filter for participant status, preserve all overview filters and sorting when returning from participant or payment editing, and use compact rectangular badges.
- Public participant lists include only effective statuses email_confirmed and paid; My registrations displays Unconfirmed, No paid ticket, Paid ticket, and Canceled.
- In My registrations, place Participant status before Payment status.

- When a player has no current ticket, use the latest Order for a canceled ticket Product or canceled Order to display payment history. A paid canceled ticket without a reversal shows Paid while Participant status can show Canceled. Keep this fallback separate from admission and replacement ticket eligibility.
- Make each Admin Payments overview row clickable to open its Payment detail, while preserving links to related records.
- On Admin Payment details, label the return link “Back to payments” and preserve overview sorting and filtering when arriving from the overview.
- Omit the current Order total from Admin Payment details; the linked Order shows its total.
- In Admin Payments, show payment status using shared status colors and offer a Not paid filter covering every non-paid status.
- Make Admin participant overview rows clickable; show the registering User on participant details and identify each Order’s ticket in parentheses.
- On Admin Order details, link each participant ticket and participant name to their respective detail pages.
- On Admin Order details, show participant age group beside ticket attendance using the shopping basket format.

- Show hostel booking payment and Order cancellation statuses separately, with linked details and preserved overview filters.
- Close filter dropdowns when clicking outside; use a direct single-select filter for hostel Order status.
- On Admin hostel booking details, avoid repeating accommodation line items already shown in the price calculation.
- Link hostel booking product names to their detail pages on Order details, showing the booking ID prefixed with #.
- In hostel booking details, show Order status only when canceled, with bold red text; omit participants in the Order and payment section.
- Show canceled Order status badges in red on user and admin Order detail pages, matching canceled payments.

- In Admin participant views, use the simplified participant and payment status labels and filters; keep user-facing status labels independent.
- On Admin participant details, show Order and Ticket links; access Payments through the Order.
- On Admin ticket details, show attendance, age group, discount, payment date and the pricing period inferred from that date; distinguish current participant details from historical pricing.
- On Admin ParticipantTicket details, display invalid admission in bold red.
- Label the user-facing submitted Order list “My Orders”; keep outstanding Order badges visible independently of dismissible notifications, and emphasize the relevant Payment and show previous attempts collapsed only on Order details.
- Use a light-blue outstanding Order banner with an alert icon and a red-on-light-red badge; right-align the “<count> unpaid” badge in the User menu, and place the blue My Orders filter button on the right.
- Make each My Orders overview card clickable to open its Order, while preserving links and payment controls inside it.
- Give link-like button actions, including Dismiss and Sign out, a pointer cursor.
- Allow owners to edit Visitor attendance and age group; keep these fields locked for Players and prevent owners from changing participant type.
- Show the participant's name prominently on their edit form without making it editable.

- Keep Mollie webhook simulation controls restricted to the development environment.

- Show User IDs in the Admin Users overview so task output can be matched to accounts.
- Keep the Admin Participants overview focused on identity, effective participant status, and shared registration notices; show Order payment details on related pages.
- Keep Admin participant overview actions on the detail page and show concise, expandable notice summaries; limit overview previews and initially show four notices on details with a See all control.
- Use a yellow sideways triangle for informational participant notices; omit participant-level payment status from Admin participant details.
- In Admin participant notices, omit the dropdown chevron when the yellow information triangle is present; show overview See all only when notices are truncated, and open the detail page at the top with notices expanded.
- In Admin participant views, display statuses as Unconfirmed, Confirmed, Paid, and Canceled; flag paid or confirmed participants whose registering User has not confirmed their email. Expanded detail notices end with a See less control.
- Show the participant’s full name beneath the Admin Participant details heading in a slightly smaller font.
- On Admin Payment details, show Mollie status simulation actions only for unpaid Payments, and refund/chargeback simulations only for paid Payments, including refunded or charged-back payments.
- Show the Admin Participant detail name in a compact white block; make submitted Admin Order rows clickable while preserving nested links and controls.
- Highlight nonzero refund and chargeback amounts on Admin Payment details with bold amber text and an amber-100 background.
- In participant notices, describe processing payments as “Payment is still processing.”
- Allow Admins to edit manual Payments recorded by an Admin through Payment-scoped routes from the Payment detail page; keep other Payments uneditable and retain the audit history.

- Preserve historical Products and Payments when correcting unpaid submitted Orders. When a User has exactly one eligible submitted Order with no payment history and an empty basket, convert that Order to draft if its Products are safe; otherwise cancel and restore eligible Products. The old conversion-to-drafts task remains obsolete.
- In historical Order correction output, say “Will cancel” in dry runs; show original and replacement Ticket, HostelBooking, Donation and Membership IDs with the draft Order; omit Product IDs, identify Orders requiring Admin review, and summarize canceled Orders and replacement counts.
- When unresolved Orders defer a User's other eligible Orders, identify both sets in a User summary rather than saying the User was skipped.

- On Admin participant details, label notices for other registrations “Other Participants from the same User” and avoid repeated headings when expanding notices.
- In Friends and donation forms, align square visibility checkboxes with their labels, show a green check inside the green circle when selected, and place explanations below; show missing required fields clearly.
- Place the donation Other amount beside its option and disable it for preset amounts. Show Friends tiers as light, tier-colored rounded buttons.
- In Friends forms, use “After production deadlines, physical or printed materials can not be changed to reflect changes here”. For disabled Friends basket checkout, say “Admin preview only. Submission and payment are disabled until Friends features are enabled.”
- Include Cancel links back to the originating basket on Friends and donation forms, and combine required-field errors into grammatical sentences.
- On User participant pages, show Friend benefits only for an active membership and Donations only when present; simplify benefits for one membership and link tiers to read-only membership details.
- Present the version 1 welcome drink and Bossche Bol as one benefit while preserving historical benefit definitions.
- On Admin participant details, link active and other Friends tiers at the top to Admin membership details, simplify benefits for one tier, and edit recognition on the membership page with context for inactive tiers.
- When Friends is enabled, label the Admin Participant detail order section “Orders” and list Orders for the participant’s tickets, donations, and Friends memberships, linking each product label to its details.
- Before User or Admin checkout, compare the displayed Friends membership benefits versions with the current versions and ask for review if they differ.
- Link benefits-change messages and basket membership labels to membership details showing the applicable benefits; draft details return to the originating basket.
- In shopping baskets, keep all add-product actions together and visible at the top while scrolling; show only populated User product sections in one white block, ordered as participant tickets, hostel bookings, Donations, then Friends memberships.
- When Friends is enabled, the empty basket message should read “Add a participant ticket, hostel booking, or other product to get started”.
- In User submitted Orders and Admin Order details, link Friends membership labels to membership details and participant names to participant details. Separate Friends and Donations on participant details with a line above Donations.
- In the Admin Orders overview, keep the Products column free of links and label Friends products “Donation” and “<tier> membership”.
- Place Sponsors under Who is here and Support the EGC as a top-level navigation item beside Contact; put Join Friends immediately above Sign out in the User menu.
- Use the membership form tier colors on the Friends page, with signed-in tier cards linking to the preselected membership form.
- When Friends purchase forms are opened from the Friends page, preserve that origin in Cancel links; link Friends/sponsor-list references to the acknowledged names on Sponsors.
- Preselect the oldest participant in User donation forms regardless of memberships; in Friends membership forms, preselect the oldest participant without a membership. Preserve explicit selections and validation errors.

- Center the Friends invitation popup in the viewport, including on mobile.

- Show the Friends invitation on every basket visit when enabled, except on refresh, immediately after dismissal, leaving a Friends or donation form, adding a Friends membership or donation, removing a product or emptying the basket, or when the user has permanently opted out.
- Label Friends and Donations explanation links that open a new tab with “(opens in a new tab)”.
- Preselect Bronze on the Friends membership form unless a tier was explicitly selected.
- Explain donations on the donation form and link to the Friends information page in a new tab.
- Label the User basket checkout button “Pay now”.
- Center the Admin Cancel order confirmation in the viewport, including on mobile.

- Title the User basket and its toolbar tooltip “My shopping basket”.
- In Admin baskets, label emptying the basket “Remove all”; use the requested registration-preservation messages and a “Don't show this message again” option for Remove all and Delete draft Order confirmations.
- Explain both basket emptying actions with “Empty your shopping basket? Participants will stay registered and can be paid for in a future order.”
- In draft deletion confirmations, mention provisional tickets and other products; describe basket contents as participant tickets and other products.
- Style the User empty-basket confirmation like the Admin basket confirmations.
- Show the empty User basket message inside the product block instead of below it.
- Show the selected Friends tier's current benefits beneath the tier selector and above the visibility checkboxes.
- Clearly separate product-type sections in the User basket; use subtler separators between products of the same type.

- Title the Friends information page ‘Support the EGC’; use online badge and physical conference badge terminology, hide benefits versions from Users, and accept only positive whole euros for custom donations and allow only digits in the amount field.

- Use a darker Bronze tier color that is clearly distinct from Gold, consistently across tier cards, selectors and online badges.

- Link Friends badges and information links to /friends without an anchor, so they open at the top of the page.

- Use a warm Gold tier color consistently across tier cards, selectors and online badges, distinct from Bronze.

- Label Admin donation and Friends membership recognition actions ‘Update preferences’.

- Leave extra space above the Friends and Donations action buttons on the Support the EGC page.

- Hide the homepage registration block’s dragon image on mobile while retaining the registration button and recently registered list.

- On the mobile homepage, show notices, the registration button, one recent news item, recently registered participants, and sponsors in that order.

- On Admin participant details, say visitors need no admission ticket; keep notice chevrons beside their summaries.
- Keep Admin Order overview product summaries compact; show the selected owner’s full name and email on hover without visible match counts.
- Link the payer on Admin Order details to the User, with the User ID on hover; identify and link underlying products in Order history when available.

- On Admin Order details, place history below products and payment attempts; link donation and participant names separately, and link existing payments in history.
- In Admin participant notices, point the disclosure arrow up while expanded and allow it to collapse the notices.

- On Support the EGC, link the introductory donation to the donation form for signed-in Users and the Donations section for guests; link ‘See below’ to that section. Include the sponsoring contact for larger donations on the donation form.

- Default public acknowledgement to checked on donation and Friends membership forms, while preserving the User's selection after validation errors.

- Default the online and physical conference badge checkbox to checked on the Friends membership form, while preserving the User's selection after validation errors.

- Label the Friends membership form badge preference ‘Display online and on my physical conference badge’.

- Title the Friends section on the Sponsors page ‘Donors and Friend of DraGo’.- In Admin Users, include Superadmins in the Admins filter and allow sorting by Role while preserving the filter.

- When applying a Product cancellation adjustment, set `Product.canceled_at` and preserve the Productable’s properties. With no Product cancellation, use the current Productable’s properties subject to existing eligibility rules.
- Record applied Product cancellations with `canceled: false` in `previous_state`, `canceled: true` in `new_state`, and the same nonempty `product_properties` in both.
- When a ticket calls for an ExecPlan and implementation, review the plan against the code, complete the milestones autonomously, and update the plan with decisions and verification as work progresses. Run the full suite before reporting completion.
- In Admin downgrade previews, separate the entitlement comparison from shared pricing and refund details. Align cancel-only actions in Admin Order product rows.
- Hostel downgrades may shorten the stay or reduce breakfasts. Show current rooms and beds as read-only, use a decrease-only breakfast button, and price from the current room configuration at the original purchase rates, including after historical room changes.
- In hostel confirmation cards, use smaller entitlement headings and show dates or cancellation on their own line. Keep the reference value separate. Show hostel stay ranges in Admin adjustment previews and history as `24 Jul - 01 Aug 2027 (8 nights)`, including the initial state.
- On Admin product detail pages, label a positive sum of refunds from applied adjustments “Expected refunds from adjustments”. Place it in the hostel Order and payment block, above the Order line for donations and Friends memberships, and below the original purchase price for tickets. Put Admin Friends membership adjustment history after benefits and recognition preferences.
- Calculate and record expected refunds per Product from its original purchase snapshot, applied adjustments, and the refund policy. Never use live Order Payments, actual refunds, chargebacks, or reconciliation flags to calculate or block an adjustment. The treasurer reconciles actual money movements separately.
- After a Product cancellation, browser Back from the confirmation result returns to its Admin Order, including without Turbo. Redirect adjustment preview submissions to a GET page with a short-lived server-side reference. Product detail pages opened from an Admin Order show Back to Order and preserve the Order overview filters.
- When an unconfirmed adjustment preview expires or is evicted, return to its originating Admin Order or Product details, preserve overview filters, and show an informative message.
- When a Product change preview is unavailable, say “This Product change preview is no longer available. Check the Product’s current state before starting another change.”
- Show Product cancellation effective dates in My Orders and User Order details. Use red “Item was canceled on <date>” on User and Admin Order details, with the recorded date and no time on Admin Order details. Use amber “Booking was adjusted” or “Ticket was adjusted” with the effective date when there is exactly one applied change. Omit the explanatory attendance and age text from Admin ticket details.
- Link owned ParticipantTickets and HostelBookings from User Order details. On those item pages, show current entitlements separately from the original purchase and dated changes. Show Price details and omit change history when there are no applied adjustments.
- On User item details, put each applied adjustment in one bullet with a dated heading and its before-and-after values below. Require effective dates for Admin changes and cancellations to be on or after the previous applied adjustment for that Product.
