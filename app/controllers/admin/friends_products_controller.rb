class Admin::FriendsProductsController < FriendsProductsController
  before_action :require_admin!, prepend: true

  private

  def set_order
    @order = Order.find(params[:id])
    return head :not_found unless @order.editable?
    if !FriendsProgram.enabled? && @order.user_id != current_user.id
      head :not_found
    end
  end

  def basket_path
    edit_admin_order_path(@order)
  end
end
