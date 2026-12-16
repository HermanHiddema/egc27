class FriendsPurchaseService
  def self.add_donation!(order:, participant:, amount_cents:, actor:, show_in_sponsor_list: false)
    validate_purchase!(order, participant, actor)
    cents = Integer(amount_cents, exception: false)
    raise ArgumentError, "Enter a donation between €0.01 and €1,000,000." unless cents && cents.between?(1, 100_000_000)

    Order.transaction do
      order.save! if order.new_record?
      order.with_lock do
        donation = Donation.create!(participant:, show_in_sponsor_list:)
        order.products.create!(productable: donation, price_cents: cents)
      end
    end
  end

  def self.add_membership!(order:, participant:, tier:, actor:, show_badge: false, show_in_sponsor_list: false)
    validate_purchase!(order, participant, actor)
    Order.transaction do
      order.save! if order.new_record?
      order.with_lock do
        participant.with_lock do
          membership = FriendMembership.new(participant:, tier:, show_badge:, show_in_sponsor_list:)
          raise ActiveRecord::RecordInvalid, membership unless membership.valid?
          if (message = membership.purchase_error)
            membership.errors.add(:base, message)
            raise ActiveRecord::RecordInvalid, membership
          end
          membership.save!
          order.add_product_to_draft!(membership)
        end
      end
    end
  end

  def self.validate_purchase!(order, participant, actor)
    raise ActiveRecord::RecordNotSaved, "Only draft Orders can be edited." unless order.editable?
    raise ActiveRecord::RecordNotSaved, "Participant must belong to the Order owner." unless participant.user_id == order.user_id
    return if FriendsProgram.enabled?
    return if actor.admin? && actor.id == order.user_id

    raise ActiveRecord::RecordNotSaved, "Friends purchases are currently disabled. Admins may preview in their own draft Order."
  end
end
