# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_30_000001) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"
  enable_extension "pgcrypto"

  create_table "active_storage_attachments", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.bigint "record_id", null: false
    t.string "record_type", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.string "content_type"
    t.datetime "created_at", null: false
    t.string "filename", null: false
    t.string "key", null: false
    t.text "metadata"
    t.string "service_name", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "articles", force: :cascade do |t|
    t.text "content_html"
    t.datetime "created_at", null: false
    t.string "slug"
    t.string "title"
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["slug"], name: "index_articles_on_slug", unique: true
    t.index ["user_id"], name: "index_articles_on_user_id"
  end

  create_table "calendar_events", force: :cascade do |t|
    t.string "color"
    t.datetime "created_at", null: false
    t.text "description"
    t.datetime "ends_at", null: false
    t.bigint "event_group_id"
    t.string "location"
    t.datetime "starts_at", null: false
    t.string "title", null: false
    t.datetime "updated_at", null: false
    t.index ["ends_at"], name: "index_calendar_events_on_ends_at"
    t.index ["event_group_id"], name: "index_calendar_events_on_event_group_id"
    t.index ["starts_at"], name: "index_calendar_events_on_starts_at"
  end

  create_table "chargebacks", force: :cascade do |t|
    t.integer "amount_cents"
    t.datetime "created_at", null: false
    t.string "mollie_chargeback_id", null: false
    t.datetime "mollie_created_at"
    t.string "mollie_payment_id"
    t.bigint "payment_id"
    t.datetime "reversed_at"
    t.integer "settlement_amount_cents"
    t.bigint "settlement_id", null: false
    t.datetime "updated_at", null: false
    t.index ["mollie_chargeback_id"], name: "index_chargebacks_on_mollie_chargeback_id", unique: true
    t.index ["payment_id"], name: "index_chargebacks_on_payment_id"
    t.index ["settlement_id"], name: "index_chargebacks_on_settlement_id"
  end

  create_table "donations", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "participant_id", null: false
    t.boolean "show_in_sponsor_list", default: false, null: false
    t.datetime "updated_at", null: false
    t.index ["participant_id"], name: "index_donations_on_participant_id"
  end

  create_table "event_groups", force: :cascade do |t|
    t.string "color"
    t.datetime "created_at", null: false
    t.string "key", null: false
    t.string "name", null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_event_groups_on_key", unique: true
  end

  create_table "event_registrations", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "event_id", null: false
    t.bigint "participant_id", null: false
    t.datetime "updated_at", null: false
    t.index ["event_id", "participant_id"], name: "index_event_registrations_on_event_id_and_participant_id", unique: true
    t.index ["event_id"], name: "index_event_registrations_on_event_id"
    t.index ["participant_id"], name: "index_event_registrations_on_participant_id"
  end

  create_table "events", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "description"
    t.datetime "ends_at", null: false
    t.string "location"
    t.datetime "starts_at", null: false
    t.string "title", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["ends_at"], name: "index_events_on_ends_at"
    t.index ["starts_at"], name: "index_events_on_starts_at"
    t.index ["user_id"], name: "index_events_on_user_id"
  end

  create_table "friend_memberships", force: :cascade do |t|
    t.string "benefits_version", null: false
    t.datetime "created_at", null: false
    t.bigint "participant_id", null: false
    t.boolean "show_badge", default: false, null: false
    t.boolean "show_in_sponsor_list", default: false, null: false
    t.string "tier", null: false
    t.datetime "updated_at", null: false
    t.index ["participant_id"], name: "index_friend_memberships_on_participant_id"
  end

  create_table "historical_order_correction_items", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "historical_order_correction_id", null: false
    t.bigint "original_product_id", null: false
    t.string "outcome", null: false
    t.bigint "replacement_product_id"
    t.datetime "updated_at", null: false
    t.index ["historical_order_correction_id"], name: "index_correction_items_on_correction_id"
    t.index ["original_product_id"], name: "index_historical_order_correction_items_on_original_product_id", unique: true
    t.index ["replacement_product_id"], name: "idx_on_replacement_product_id_198a9808b6"
  end

  create_table "historical_order_correction_notices", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "dismissed_at"
    t.boolean "ticket_only", default: false, null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["user_id"], name: "index_historical_order_correction_notices_on_user_id", unique: true
  end

  create_table "historical_order_corrections", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "order_id", null: false
    t.string "restoration_mode", null: false
    t.datetime "updated_at", null: false
    t.index ["order_id"], name: "index_historical_order_corrections_on_order_id", unique: true
  end

  create_table "hostel_bookings", force: :cascade do |t|
    t.integer "amount_cents", null: false
    t.date "arrival_date", null: false
    t.integer "breakfast_price_cents", null: false
    t.integer "breakfasts", default: 0, null: false
    t.datetime "created_at", null: false
    t.date "departure_date", null: false
    t.integer "double_room_price_cents", null: false
    t.integer "double_rooms", default: 0, null: false
    t.integer "female_dorm_bed_price_cents", null: false
    t.integer "female_dorm_beds", default: 0, null: false
    t.integer "mixed_dorm_bed_price_cents", null: false
    t.integer "mixed_dorm_beds", default: 0, null: false
    t.date "priced_on", null: false
    t.integer "single_room_price_cents", null: false
    t.integer "single_rooms", default: 0, null: false
    t.integer "six_person_room_price_cents", null: false
    t.integer "six_person_rooms", default: 0, null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["user_id"], name: "index_hostel_bookings_on_user_id"
  end

  create_table "menu_items", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "label", null: false
    t.bigint "menu_id", null: false
    t.boolean "open_in_new_tab", default: false, null: false
    t.bigint "page_id"
    t.bigint "parent_id"
    t.integer "position", default: 0, null: false
    t.datetime "updated_at", null: false
    t.string "url"
    t.boolean "visible", default: true, null: false
    t.index ["menu_id", "parent_id", "position"], name: "index_menu_items_on_menu_id_and_parent_id_and_position"
    t.index ["menu_id"], name: "index_menu_items_on_menu_id"
    t.index ["page_id"], name: "index_menu_items_on_page_id"
    t.index ["parent_id"], name: "index_menu_items_on_parent_id"
  end

  create_table "menus", force: :cascade do |t|
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.string "location", null: false
    t.string "name", null: false
    t.datetime "updated_at", null: false
    t.index ["location"], name: "index_menus_on_location", unique: true
  end

  create_table "newsletter_deliveries", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "delivered_at"
    t.bigint "newsletter_id", null: false
    t.bigint "newsletter_subscription_id", null: false
    t.datetime "updated_at", null: false
    t.index ["newsletter_id", "newsletter_subscription_id"], name: "index_newsletter_deliveries_on_newsletter_and_subscription", unique: true
    t.index ["newsletter_subscription_id"], name: "index_newsletter_deliveries_on_newsletter_subscription_id"
  end

  create_table "newsletter_subscriptions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "email", null: false
    t.string "first_name"
    t.string "last_name"
    t.boolean "subscribed", default: true, null: false
    t.string "unsubscribe_token"
    t.datetime "unsubscribed_at"
    t.datetime "updated_at", null: false
    t.index ["email"], name: "index_newsletter_subscriptions_on_email", unique: true
    t.index ["unsubscribe_token"], name: "index_newsletter_subscriptions_on_unsubscribe_token", unique: true
  end

  create_table "newsletters", force: :cascade do |t|
    t.text "content_html", null: false
    t.datetime "created_at", null: false
    t.datetime "sent_at"
    t.string "subject", null: false
    t.string "title", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["sent_at"], name: "index_newsletters_on_sent_at"
    t.index ["user_id"], name: "index_newsletters_on_user_id"
  end

  create_table "notices", force: :cascade do |t|
    t.boolean "active", default: true, null: false
    t.text "body"
    t.datetime "created_at", null: false
    t.string "title", null: false
    t.datetime "updated_at", null: false
  end

  create_table "order_correction_locks", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.boolean "enabled", default: false, null: false
    t.datetime "updated_at", null: false
    t.check_constraint "id = 1", name: "order_correction_lock_singleton"
  end

  create_table "orders", force: :cascade do |t|
    t.datetime "cancelled_at"
    t.datetime "created_at", null: false
    t.string "status", default: "draft", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["user_id"], name: "index_orders_on_user_id"
    t.index ["user_id"], name: "index_orders_one_draft_per_user", unique: true, where: "((status)::text = 'draft'::text)"
    t.check_constraint "status::text <> 'canceled'::text OR cancelled_at IS NOT NULL", name: "canceled_orders_have_timestamp"
    t.check_constraint "status::text = ANY (ARRAY['draft'::character varying::text, 'submitted'::character varying::text, 'canceled'::character varying::text])", name: "orders_status_valid"
  end

  create_table "pages", force: :cascade do |t|
    t.string "access_level", default: "public", null: false
    t.text "content_html"
    t.datetime "created_at", null: false
    t.string "slug", null: false
    t.string "title", null: false
    t.datetime "updated_at", null: false
    t.index ["slug"], name: "index_pages_on_slug", unique: true
  end

  create_table "participant_tickets", force: :cascade do |t|
    t.string "attendance_option_override"
    t.datetime "created_at", null: false
    t.boolean "friends_prompt_pending", default: false, null: false
    t.datetime "invalidated_at"
    t.bigint "participant_id", null: false
    t.datetime "updated_at", null: false
    t.index ["participant_id"], name: "index_participant_tickets_on_participant_id"
  end

  create_table "participants", force: :cascade do |t|
    t.boolean "accepted_privacy_policy", default: false, null: false
    t.boolean "accepted_terms_and_conditions", default: false, null: false
    t.string "admin_status"
    t.string "age_group", null: false
    t.string "club", null: false
    t.string "country", null: false
    t.datetime "created_at", null: false
    t.string "egd_pin"
    t.string "email", null: false
    t.string "first_name", null: false
    t.boolean "first_week", default: true
    t.string "gender"
    t.boolean "image_use_consent", default: false, null: false
    t.string "last_name", null: false
    t.string "participant_type", default: "player", null: false
    t.string "phone"
    t.integer "rank"
    t.integer "rating"
    t.boolean "second_week", default: true
    t.boolean "ticket_addition_deferred", default: false, null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.uuid "uuid", default: -> { "gen_random_uuid()" }, null: false
    t.boolean "weekend", default: true
    t.index ["created_at"], name: "index_participants_on_created_at"
    t.index ["egd_pin"], name: "index_participants_on_egd_pin", unique: true
    t.index ["email"], name: "index_participants_on_email"
    t.index ["gender"], name: "index_participants_on_gender"
    t.index ["participant_type"], name: "index_participants_on_participant_type"
    t.index ["phone"], name: "index_participants_on_phone"
    t.index ["rating"], name: "index_participants_on_rating"
    t.index ["user_id"], name: "index_participants_on_user_id"
    t.index ["uuid"], name: "index_participants_on_uuid", unique: true
  end

  create_table "payments", force: :cascade do |t|
    t.integer "amount_cents", null: false
    t.integer "amount_charged_back_cents", default: 0
    t.integer "amount_refunded_cents", default: 0
    t.boolean "confirmation_sent", default: false, null: false
    t.datetime "created_at", null: false
    t.string "description", null: false
    t.string "mollie_payment_id"
    t.bigint "order_id", null: false
    t.jsonb "order_snapshot"
    t.date "payment_date"
    t.string "payment_method"
    t.string "provider", default: "mollie", null: false
    t.jsonb "purchase_context"
    t.boolean "reconciliation_required", default: false, null: false
    t.string "reference"
    t.bigint "settlement_id"
    t.string "status", default: "open", null: false
    t.datetime "updated_at", null: false
    t.index ["mollie_payment_id"], name: "index_payments_on_mollie_payment_id", unique: true
    t.index ["order_id"], name: "index_payments_on_order_id"
    t.index ["provider"], name: "index_payments_on_provider"
    t.index ["settlement_id"], name: "index_payments_on_settlement_id"
    t.index ["status"], name: "index_payments_on_status"
  end

  create_table "pg_search_documents", force: :cascade do |t|
    t.text "content"
    t.datetime "created_at", null: false
    t.bigint "searchable_id", null: false
    t.string "searchable_type", null: false
    t.datetime "updated_at", null: false
    t.index ["searchable_type", "searchable_id"], name: "index_pg_search_documents_on_searchable"
  end

  create_table "product_adjustments", force: :cascade do |t|
    t.integer "additional_charge_cents", default: 0, null: false
    t.string "adjustment_type", null: false
    t.bigint "admin_id"
    t.jsonb "calculation_inputs", default: {}, null: false
    t.datetime "created_at", null: false
    t.string "currency", default: "EUR", null: false
    t.date "effective_date"
    t.jsonb "new_state", default: {}, null: false
    t.jsonb "previous_state", default: {}, null: false
    t.bigint "product_id", null: false
    t.text "reason"
    t.integer "refund_cents", default: 0, null: false
    t.integer "sequence", null: false
    t.jsonb "settlement_references", default: {}, null: false
    t.string "status", null: false
    t.datetime "updated_at", null: false
    t.index ["admin_id"], name: "index_product_adjustments_on_admin_id"
    t.index ["product_id", "sequence"], name: "index_product_adjustments_on_product_id_and_sequence", unique: true
    t.index ["product_id"], name: "index_product_adjustments_on_product_id"
    t.index ["product_id"], name: "index_product_adjustments_one_pending_per_product", unique: true, where: "(((adjustment_type)::text <> 'initial_state'::text) AND ((status)::text = 'pending'::text))"
    t.check_constraint "additional_charge_cents >= 0 AND refund_cents >= 0 AND (additional_charge_cents = 0 OR refund_cents = 0)", name: "product_adjustments_amounts"
    t.check_constraint "adjustment_type::text = 'initial_state'::text AND sequence = 0 AND status::text = 'applied'::text AND additional_charge_cents = 0 AND refund_cents = 0 OR (adjustment_type::text = ANY (ARRAY['change'::character varying, 'cancellation'::character varying]::text[])) AND sequence > 0", name: "product_adjustments_type_and_sequence"
    t.check_constraint "currency::text = 'EUR'::text", name: "product_adjustments_currency"
    t.check_constraint "status::text = ANY (ARRAY['pending'::character varying, 'applied'::character varying, 'abandoned'::character varying]::text[])", name: "product_adjustments_status"
  end

  create_table "products", force: :cascade do |t|
    t.datetime "canceled_at"
    t.datetime "created_at", null: false
    t.bigint "order_id", null: false
    t.integer "price_cents", null: false
    t.bigint "productable_id", null: false
    t.string "productable_type", null: false
    t.datetime "updated_at", null: false
    t.index ["order_id"], name: "index_products_on_order_id"
    t.index ["productable_type", "productable_id"], name: "index_products_on_productable", unique: true
    t.check_constraint "productable_type::text = ANY (ARRAY['ParticipantTicket'::character varying::text, 'HostelBooking'::character varying::text, 'Donation'::character varying::text, 'FriendMembership'::character varying::text])", name: "products_supported_productable_types"
  end

  create_table "refunds", force: :cascade do |t|
    t.integer "amount_cents"
    t.datetime "created_at", null: false
    t.string "description"
    t.datetime "mollie_created_at"
    t.string "mollie_payment_id"
    t.string "mollie_refund_id", null: false
    t.bigint "payment_id"
    t.integer "settlement_amount_cents"
    t.bigint "settlement_id", null: false
    t.string "status"
    t.datetime "updated_at", null: false
    t.index ["mollie_refund_id"], name: "index_refunds_on_mollie_refund_id", unique: true
    t.index ["payment_id"], name: "index_refunds_on_payment_id"
    t.index ["settlement_id"], name: "index_refunds_on_settlement_id"
  end

  create_table "settlements", force: :cascade do |t|
    t.integer "amount_cents", default: 0, null: false
    t.datetime "created_at", null: false
    t.string "mollie_balance_id"
    t.datetime "mollie_created_at"
    t.string "mollie_settlement_id", null: false
    t.jsonb "other_payments", default: [], null: false
    t.boolean "payments_complete", default: false, null: false
    t.jsonb "periods", default: {}, null: false
    t.string "reference"
    t.datetime "settled_at"
    t.string "status", null: false
    t.datetime "updated_at", null: false
    t.index ["mollie_settlement_id"], name: "index_settlements_on_mollie_settlement_id", unique: true
  end

  create_table "sponsors", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "description"
    t.string "name", null: false
    t.jsonb "social_media_links", default: {}, null: false
    t.datetime "updated_at", null: false
    t.string "website"
  end

  create_table "users", force: :cascade do |t|
    t.datetime "confirmation_sent_at"
    t.string "confirmation_token"
    t.datetime "confirmed_at"
    t.datetime "created_at", null: false
    t.datetime "current_sign_in_at"
    t.string "current_sign_in_ip"
    t.string "email", default: "", null: false
    t.string "encrypted_password", default: "", null: false
    t.boolean "friends_prompt_opted_out", default: false, null: false
    t.string "full_name"
    t.datetime "last_sign_in_at"
    t.string "last_sign_in_ip"
    t.string "magic_link_token"
    t.datetime "remember_created_at"
    t.datetime "reset_password_sent_at"
    t.string "reset_password_token"
    t.string "role", default: "regular", null: false
    t.integer "sign_in_count", default: 0, null: false
    t.string "unconfirmed_email"
    t.datetime "updated_at", null: false
    t.index ["confirmation_token"], name: "index_users_on_confirmation_token", unique: true
    t.index ["email"], name: "index_users_on_email", unique: true
    t.index ["reset_password_token"], name: "index_users_on_reset_password_token", unique: true
  end

  create_table "versions", force: :cascade do |t|
    t.datetime "created_at"
    t.string "event", null: false
    t.bigint "item_id", null: false
    t.string "item_type", null: false
    t.text "object"
    t.text "object_changes"
    t.bigint "order_id"
    t.string "whodunnit"
    t.index ["item_type", "item_id"], name: "index_versions_on_item_type_and_item_id"
    t.index ["order_id"], name: "index_versions_on_order_id"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "articles", "users"
  add_foreign_key "calendar_events", "event_groups"
  add_foreign_key "chargebacks", "payments", on_delete: :nullify
  add_foreign_key "chargebacks", "settlements"
  add_foreign_key "donations", "participants"
  add_foreign_key "event_registrations", "events"
  add_foreign_key "event_registrations", "participants"
  add_foreign_key "events", "users"
  add_foreign_key "friend_memberships", "participants"
  add_foreign_key "historical_order_correction_items", "historical_order_corrections"
  add_foreign_key "historical_order_correction_items", "products", column: "original_product_id"
  add_foreign_key "historical_order_correction_items", "products", column: "replacement_product_id", on_delete: :nullify
  add_foreign_key "historical_order_correction_notices", "users", on_delete: :cascade
  add_foreign_key "historical_order_corrections", "orders"
  add_foreign_key "hostel_bookings", "users"
  add_foreign_key "menu_items", "menu_items", column: "parent_id"
  add_foreign_key "menu_items", "menus"
  add_foreign_key "menu_items", "pages"
  add_foreign_key "newsletter_deliveries", "newsletter_subscriptions", on_delete: :cascade
  add_foreign_key "newsletter_deliveries", "newsletters", on_delete: :cascade
  add_foreign_key "newsletters", "users"
  add_foreign_key "orders", "users"
  add_foreign_key "participant_tickets", "participants"
  add_foreign_key "participants", "users"
  add_foreign_key "payments", "orders"
  add_foreign_key "payments", "settlements"
  add_foreign_key "product_adjustments", "products"
  add_foreign_key "product_adjustments", "users", column: "admin_id"
  add_foreign_key "products", "orders"
  add_foreign_key "refunds", "payments", on_delete: :nullify
  add_foreign_key "refunds", "settlements"
  # PostgreSQL trigger protecting applied product adjustments.
  execute <<~'SQL'
    CREATE OR REPLACE FUNCTION public.protect_applied_product_adjustments()
     RETURNS trigger
     LANGUAGE plpgsql
    AS $function$
    BEGIN
      IF OLD.status = 'applied' THEN
        RAISE EXCEPTION 'Applied product adjustments are immutable';
      END IF;
      IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
      IF OLD.status = 'abandoned' AND NEW.status IS DISTINCT FROM OLD.status THEN
        RAISE EXCEPTION 'Abandoned product adjustments cannot change status';
      END IF;
      RETURN NEW;
    END;
    $function$;
    CREATE TRIGGER protect_applied_product_adjustments BEFORE DELETE OR UPDATE ON public.product_adjustments FOR EACH ROW EXECUTE FUNCTION protect_applied_product_adjustments();
  SQL
end
