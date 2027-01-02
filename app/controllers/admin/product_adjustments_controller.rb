class Admin::ProductAdjustmentsController < ApplicationController
  include EuropeanDateParameters

  PREVIEW_EXPIRED = "This preview has expired. Start the adjustment again."
  CHANGE_PREVIEW_UNAVAILABLE = "This Product change preview is no longer available. Check the Product’s current state before starting another change."

  class Form
    include ActiveModel::Model
    include ActiveModel::Attributes

    attribute :effective_date, :date
    attribute :reason, :string
    attribute :attendance_option, :string
    attribute :arrival_date, :date
    attribute :departure_date, :date
    attribute :breakfasts, :string
  end

  before_action :require_admin!
  before_action :load_product

  def new
    if (error = ProductAdjustmentWorkflow.eligibility_error(@product))
      return redirect_to adjustment_return_path, alert: error
    end
    if @type == "change" && !ProductAdjustmentWorkflow.change_available?(@product)
      return redirect_to adjustment_return_path, alert: "No further downgrade is available for this Product."
    end

    @form = Form.new(defaults.merge("effective_date" => Date.current))
  end

  def show_preview
    no_store
    @preview_reference = params[:preview_reference]
    key = preview_cache_key(@preview_reference)
    if !key || @product.canceled?
      return redirect_to helpers.admin_order_product_return_path(@product)
    end

    @preview = Rails.cache.read(key)&.fetch(:preview)
    return redirect_to adjustment_return_path, alert: preview_unavailable_message unless @preview

    unless @product.product_adjustments.last&.sequence == @preview.sequence
      return redirect_to helpers.admin_order_product_return_path(@product)
    end

    render :preview
  end

  def preview
    input = params.expect(adjustment: [:effective_date, :reason, *change_fields])
    dates = [:effective_date] + (change_fields & [:arrival_date, :departure_date])
    input = normalize_european_dates(input, dates:)
    @form = Form.new(defaults.merge(input.to_h))
    if (params[:adjustment].keys - %w[effective_date reason] - change_fields.map(&:to_s)).any?
      raise ProductAdjustmentWorkflow::Invalid, "The form contains fields that cannot be changed for this Product."
    end
    return render :new if params[:edit_proposal] == "1"

    preview = workflow.preview(type: @type, effective_date: input[:effective_date], reason: input[:reason],
      changes: input.slice(*change_fields).to_h)
    reference = SecureRandom.hex(16)
    stored = Rails.cache.write(preview_cache_key(reference), { preview:, confirmation: workflow.confirmation_for(preview) },
      expires_in: ProductAdjustmentWorkflow::PREVIEW_LIFETIME)
    raise ProductAdjustmentWorkflow::Invalid, "Could not save this preview. Try previewing the adjustment again." unless stored

    navigation = helpers.admin_product_adjustment_navigation(@product, origin: params[:origin])
    redirect_to preview_admin_order_product_adjustments_path(@order, @product, type: @type, preview_reference: reference, **navigation),
      status: :see_other
  rescue ProductAdjustmentWorkflow::Invalid => error
    add_european_date_errors(@form)
    @form.errors.add(:base, error.message) if @form.errors.empty?
    render :new, status: :unprocessable_entity
  end

  def create
    key = preview_cache_key(params[:preview_reference])
    confirmation = Rails.cache.read(key)&.fetch(:confirmation) if key
    if key && !confirmation && !@product.canceled?
      return redirect_to adjustment_return_path, alert: preview_unavailable_message, status: :see_other
    end

    adjustment = workflow.apply!(confirmation, type: @type)
    redirect_to adjustment_return_path, notice: "#{adjustment.label} applied. Expected refund #{Settlement.format_cents(adjustment.refund_cents)}.",
      status: :see_other
  rescue ProductAdjustmentWorkflow::Invalid => error
    flash.now[:alert] = error.message
    @unavailable = ProductAdjustmentWorkflow.eligibility_error(@product)
    @form = Form.new(defaults.merge("effective_date" => Date.current))
    render :new, status: :unprocessable_entity
  end

  private

  def preview_unavailable_message
    @type == "change" ? CHANGE_PREVIEW_UNAVAILABLE : PREVIEW_EXPIRED
  end

  def load_product
    @order = Order.find(params[:order_id])
    @product = @order.products.find(params[:product_id])
    @type = params[:type]
    raise ActiveRecord::RecordNotFound unless @type.in?(%w[cancellation change])
  end

  def preview_cache_key(reference)
    return unless reference.is_a?(String) && reference.match?(/\A[0-9a-f]{32}\z/)

    ["product-adjustment-preview", current_user.id, @order.id, @product.id, @type, reference]
  end

  def change_fields
    return [] unless @type == "change"

    case @product.productable
    when ParticipantTicket then [:attendance_option]
    when HostelBooking then HostelBooking::ADJUSTMENT_FIELDS.map(&:to_sym)
    else []
    end
  end

  def defaults
    case @product.productable
    when ParticipantTicket then { "attendance_option" => @product.productable.attendance_option }
    when HostelBooking then @product.productable.attributes.slice(*HostelBooking::ADJUSTMENT_FIELDS)
    else {}
    end
  end

  def adjustment_return_path
    helpers.admin_product_adjustment_return_path(@product)
  end

  def workflow
    ProductAdjustmentWorkflow.new(product: @product, admin: current_user)
  end
end
