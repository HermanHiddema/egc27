class Admin::OrderPaymentsController < ApplicationController
  include EuropeanDateParameters
  before_action :require_admin!
  before_action :set_order

  def new
    return redirect_to admin_order_path(@order), alert: "Friends purchases are currently disabled" if @order.friends_products_blocked?
    return redirect_to admin_order_path(@order), alert: "This Order cannot accept a payment." if @order.closed? || @order.payments.pending_or_open.exists? || @order.payments.where(reconciliation_required: true).exists?
    old_benefits_versions = @order.membership_benefits_versions
    OrderRepricingService.call(order: @order)
    if @order.draft? && old_benefits_versions != @order.membership_benefits_versions
      flash[:friends_benefits_changed] = "alert"
      return redirect_to edit_admin_order_path(@order), alert: "Friends benefits changed. Review the updated package before payment."
    end
    @order.association(:products).reset
    load_products
    @payment = @order.payments.build(
      amount_cents: @order.total_cents,
      description: "EGC 2027 Order ##{@order.id} (#{@order.products.count} items)",
      provider: "manual", payment_method: "bank_transfer", payment_date: Date.current,
      status: "paid"
    )
    render "admin/payments/order_new"
  end

  def create
    permitted = payment_params
    price_changed = false
    ActiveRecord::Base.transaction do
      @order.with_lock do
        raise ActiveRecord::RecordNotSaved, "Friends purchases are currently disabled" if @order.friends_products_blocked?
        raise ActiveRecord::RecordNotSaved, @order.friends_purchase_error if @order.friends_purchase_error
        raise ActiveRecord::RecordNotSaved, "This Order is canceled." if @order.cancelled?
        raise ActiveRecord::RecordNotSaved, "This Order already has a successful Payment." if @order.payments.completed.exists?
        raise ActiveRecord::RecordNotSaved, "An active Payment already exists for this Order." if @order.payments.pending_or_open.exists?
        @order.draft? ? @order.prepare_for_payment! : OrderRepricingService.call(order: @order)
        versions = params[:confirmed_benefits_versions]
        confirmed_versions = versions.nil? ? {} : (versions.to_unsafe_h if versions.is_a?(ActionController::Parameters))
        if @order.draft? && confirmed_versions != @order.membership_benefits_versions
          raise ActiveRecord::RecordNotSaved, "Friends benefits changed. Review the updated package before recording payment."
        end
        if params[:confirmed_total_cents].to_s != @order.total_cents.to_s
          price_changed = true
          next
        end
        @payment = @order.payments.build(permitted.merge(amount_cents: @order.total_cents, provider: "manual", mollie_payment_id: nil, status: "paid"))
        @payment.save!
      end
    end
    if price_changed
      return redirect_to new_admin_order_payment_path(@order), alert: "The Order total changed. Review the complete Order before recording payment."
    end
    redirect_to admin_order_path(@order), notice: "Manual Payment was recorded for Order ##{@order.id}."
  rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotSaved => e
    @payment ||= @order.payments.build
    @payment.errors.add(:base, e.message) unless e.is_a?(ActiveRecord::RecordInvalid)
    add_european_date_errors(@payment)
    @order.association(:products).reset
    load_products
    render "admin/payments/order_new", status: :unprocessable_entity
  end

  private

  def set_order
    @order = Order.includes(:products, :payments).find(params[:order_id])
    load_products
  end

  def load_products
    @products = @order.products_for_display
  end

  def payment_params
    normalize_european_dates(params.require(:payment).permit(:description, :payment_method, :payment_date, :reference), dates: [:payment_date])
  end
end
