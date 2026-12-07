class AllowFriendsProductTypes < ActiveRecord::Migration[8.1]
  def up
    remove_check_constraint :products, name: "products_supported_productable_types"
    add_check_constraint :products, "productable_type IN ('ParticipantTicket', 'HostelBooking', 'Donation', 'FriendMembership')", name: "products_supported_productable_types"
  end

  def down
    remove_check_constraint :products, name: "products_supported_productable_types"
    add_check_constraint :products, "productable_type IN ('ParticipantTicket', 'HostelBooking')", name: "products_supported_productable_types"
  end
end
