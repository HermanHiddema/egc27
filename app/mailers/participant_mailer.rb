class ParticipantMailer < ApplicationMailer
  def payment_confirmation(payment)
    @payment = payment
    @participants = payment.participants.order(:last_name, :first_name, :id)
    @participant = @participants.first
    @hostel_bookings = payment.hostel_bookings
    @friends_products = payment.products.includes(:productable).select { |product| product.productable.is_a?(Donation) || product.productable.is_a?(FriendMembership) }

    mail(
      to: payment.order.user.email,
      subject: "EGC 2027 – Payment received"
    )
  end
end
