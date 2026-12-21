class ApplicationController < ActionController::Base
  include PaperTrail::Rails::Controller

  # Changes to the importmap will invalidate the etag for HTML responses
  stale_when_importmap_changes

  before_action :authenticate_user!, unless: :devise_controller?
  before_action :configure_permitted_parameters, if: :devise_controller?
  before_action :set_navigation_menus
  before_action :set_paper_trail_whodunnit
  around_action :protect_order_correction_writes

  helper_method :outstanding_orders, :dismissed_outstanding_order_ids, :friends_visible?

  def friends_visible?
    FriendsProgram.enabled? || current_user&.admin?
  end

  def outstanding_orders
    @outstanding_orders ||= current_user.orders.submitted.where(cancelled_at: nil)
      .where.not(id: Payment.completed.select(:order_id))
      .joins(:payments).where("payments.status IN (?) OR payments.reconciliation_required = ?", Payment::RETRYABLE_MOLLIE_STATUSES, true).distinct.to_a
  end

  def dismissed_outstanding_order_ids
    Rails.cache.read(dismissed_outstanding_orders_cache_key) || []
  end

  def dismiss_outstanding_orders!
    Rails.cache.write(dismissed_outstanding_orders_cache_key, outstanding_orders.map(&:id), expires_in: 1.year)
  end

  def visitor_friends_prompt
    return if devise_controller? || !user_signed_in? || request.headers["Purpose"] == "prefetch" || request.headers["Sec-Purpose"].to_s.include?("prefetch") || request.headers["X-Sec-Purpose"].to_s.include?("prefetch")
    pending = session[:visitor_friends_prompt]
    return unless pending && pending["user_id"] == current_user.id

    session.delete(:visitor_friends_prompt)
    return unless FriendsProgram.enabled? && !current_user.friends_prompt_opted_out?
    return if controller_path == "orders" && action_name == "show"

    current_user.participants.find_by(uuid: pending["participant_id"])
  end
  helper_method :visitor_friends_prompt

  protected

  # A shared advisory lock lets existing requests finish before a maintainer
  # enables the lock without changing the requests' transaction boundaries.
  def protect_order_correction_writes
    return yield unless order_correction_write?

    OrderCorrectionLock.with_advisory_lock do
      @order_correction_locked = OrderCorrectionLock.enabled?
      if @order_correction_locked && !(controller_path == "orders" && action_name == "show")
        render plain: OrderCorrectionLock::MESSAGE, status: :service_unavailable
      else
        yield
      end
    end
  end

  def order_correction_write?
    return false if controller_path == "payments" && action_name == "webhook"
    return false if devise_controller? && controller_path == "users/sessions"

    return true unless request.get? || request.head?

    # These GET actions have side effects such as repricing or confirmation.
    { "orders" => %w[show new_participant], "users/confirmations" => %w[show],
      "hostel_bookings" => %w[edit], "admin/orders" => %w[edit],
      "admin/order_hostel_bookings" => %w[edit], "admin/order_payments" => %w[new] }
      .fetch(controller_path, []).include?(action_name)
  end

  def dismissed_outstanding_orders_cache_key
    "users/#{current_user.id}/dismissed_outstanding_order_ids"
  end

  # After signing in, send users to their own registrations by default, which is the most
  # useful landing spot. Still honors a stored return-to location when present (e.g. when
  # authentication was required mid-flow).
  def after_sign_in_path_for(resource)
    stored_location_for(resource) || mine_participants_path
  end

  def require_creator!
    redirect_to root_path, alert: "You are not authorized to perform this action." unless current_user&.can_create?
  end

  def require_editor!
    redirect_to root_path, alert: "You are not authorized to perform this action." unless current_user&.can_edit?
  end

  def require_admin!
    redirect_to root_path, alert: "You are not authorized to perform this action." unless current_user&.can_delete?
  end

  def configure_permitted_parameters
    devise_parameter_sanitizer.permit(:account_update, keys: [:full_name])
  end

  def set_navigation_menus
    @header_menu = Menu.active.find_by(location: "header")

    if @header_menu.present?
      @header_menu_root_items = @header_menu.menu_items
        .visible
        .roots
        .ordered
        .includes(:page, children: [:page, { children: :page }])
        .select { |item| item.visible_to?(current_user) }

      # Older menus place Sponsors at the root. Present that existing entry under
      # Who is here without rewriting an administrator-managed menu.
      if @header_menu_root_items.any? { |item| item.label == "Who is here" }
        @header_sponsor_item = @header_menu_root_items.find { |item| item.label == "Sponsors" }
        @header_menu_root_items = @header_menu_root_items.reject { |item| item == @header_sponsor_item }
      end
    end

    @footer_menu = Menu.active.find_by(location: "footer")

    if @footer_menu.present?
      @footer_menu_root_items = @footer_menu.menu_items
        .visible
        .roots
        .ordered
        .includes(:page)
        .select { |item| item.visible_to?(current_user) }
    end

    # The user menu is only rendered inside the account dropdown, so it is only
    # loaded for signed-in users.
    return unless user_signed_in?

    @user_menu = Menu.active.find_by(location: "user")

    if @user_menu.present?
      @user_menu_root_items = @user_menu.menu_items
        .visible
        .roots
        .ordered
        .includes(:page)
        .select { |item| item.visible_to?(current_user) }
    end
  end
end
