require "test_helper"

class OrderPricingConcurrencyTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  test "registration waits for a concurrent payment and defers its ticket" do
    owner = users(:one)
    booking = owner.hostel_bookings.create!(arrival_date: Date.new(2027, 7, 24), departure_date: Date.new(2027, 7, 25), mixed_dorm_beds: 1)
    order_id = booking.order.id
    locked = Queue.new
    release = Queue.new
    attempted = Queue.new
    created = Queue.new
    source_id = participants(:three).id

    checkout = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        order = Order.find(order_id)
        order.with_lock do
          order.payments.create!(amount_cents: order.total_cents, description: "Checkout", status: "pending")
          locked << true
          release.pop
        end
      end
    end
    locked.pop
    registration = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        participant = Participant.find(source_id).dup
        participant.uuid = SecureRandom.uuid
        participant.egd_pin = nil
        attempted << ActiveRecord::Base.connection.select_value("SELECT pg_backend_pid()")
        participant.save!
        created << participant.id
      end
    end
    wait_for_lock_wait(attempted.pop)
    release << true
    checkout.value
    registration.value
    participant = Participant.find(created.pop)
    assert participant.ticket_addition_deferred?
    assert_empty participant.participant_tickets
    assert_equal 1, Product.where(order_id: order_id).count
  ensure
    release << true if checkout&.alive?
    checkout&.join
    registration&.join
    participant_id = created&.pop(true) rescue nil
    Participant.where(id: participant&.id || participant_id).delete_all if participant || participant_id
    Payment.where(order_id: order_id).delete_all if order_id
    Product.where(order_id: order_id).delete_all if order_id
    HostelBooking.where(id: booking.id).delete_all if booking&.persisted?
    Order.where(id: order_id).delete_all if order_id
  end

  test "membership purchase waits for the order before locking the participant" do
    previous_friends_enabled = ENV["FRIENDS_ENABLED"]
    ENV["FRIENDS_ENABLED"] = "true"
    participant = participants(:three).dup
    participant.uuid = SecureRandom.uuid
    participant.egd_pin = nil
    participant.save!
    order_id = participant.order.id
    locked = Queue.new
    release = Queue.new
    attempted = Queue.new

    holder = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        Order.find(order_id).with_lock do
          locked << true
          release.pop
        end
      end
    end
    locked.pop

    purchase = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        buyer = Participant.find(participant.id)
        order = Order.find(order_id)
        attempted << ActiveRecord::Base.connection.select_value("SELECT pg_backend_pid()")
        FriendsPurchaseService.add_membership!(order: order, participant: buyer, tier: "bronze", actor: buyer.user)
      end
    end
    wait_for_lock_wait(attempted.pop)
    Participant.transaction { Participant.lock("FOR UPDATE NOWAIT").find(participant.id) }
    release << true
    holder.value
    purchase.value
    assert FriendMembership.joins(:product).exists?(participant_id: participant.id, products: { order_id: order_id })
  ensure
    release << true if holder&.alive?
    holder&.join
    purchase&.join
    if participant&.persisted?
      membership_ids = FriendMembership.where(participant_id: participant.id).pluck(:id)
      Product.where(productable_type: "FriendMembership", productable_id: membership_ids).delete_all
      FriendMembership.where(id: membership_ids).delete_all
      ticket_ids = ParticipantTicket.where(participant_id: participant.id).pluck(:id)
      Product.where(productable_type: "ParticipantTicket", productable_id: ticket_ids).delete_all
      ParticipantTicket.where(id: ticket_ids).delete_all
      Order.where(id: order_id).delete_all if order_id
      participant.delete
    end
    ENV["FRIENDS_ENABLED"] = previous_friends_enabled
  end

  test "donation purchase waits for the order before locking the participant" do
    previous_friends_enabled = ENV["FRIENDS_ENABLED"]
    ENV["FRIENDS_ENABLED"] = "true"
    participant = participants(:three).dup
    participant.uuid = SecureRandom.uuid
    participant.egd_pin = nil
    participant.save!
    order_id = participant.order.id
    locked = Queue.new
    release = Queue.new
    attempted = Queue.new

    holder = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        Order.find(order_id).with_lock do
          locked << true
          release.pop
        end
      end
    end
    locked.pop

    purchase = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        buyer = Participant.find(participant.id)
        order = Order.find(order_id)
        attempted << ActiveRecord::Base.connection.select_value("SELECT pg_backend_pid()")
        FriendsPurchaseService.add_donation!(order: order, participant: buyer, amount_cents: 2_000, actor: buyer.user)
      end
    end
    wait_for_lock_wait(attempted.pop)
    Participant.transaction { Participant.lock("FOR UPDATE NOWAIT").find(participant.id) }
    release << true
    holder.value
    purchase.value
    assert Donation.joins(:product).exists?(participant_id: participant.id, products: { order_id: order_id })
  ensure
    release << true if holder&.alive?
    holder&.join
    purchase&.join
    if participant&.persisted?
      donation_ids = Donation.where(participant_id: participant.id).pluck(:id)
      Product.where(productable_type: "Donation", productable_id: donation_ids).delete_all
      Donation.where(id: donation_ids).delete_all
      ticket_ids = ParticipantTicket.where(participant_id: participant.id).pluck(:id)
      Product.where(productable_type: "ParticipantTicket", productable_id: ticket_ids).delete_all
      ParticipantTicket.where(id: ticket_ids).delete_all
      Order.where(id: order_id).delete_all if order_id
      participant.delete
    end
    ENV["FRIENDS_ENABLED"] = previous_friends_enabled
  end

  test "concurrent checkout attempts create at most one active payment" do
    participant = participants(:three).dup
    participant.uuid = SecureRandom.uuid
    participant.egd_pin = nil
    participant.save!
    order_id = participant.order.id
    gate = Queue.new
    results = Queue.new
    threads = 2.times.map do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          gate.pop
          order = Order.find(order_id)
          begin
            payment = order.payments.create!(amount_cents: order.total_cents, description: "Concurrent attempt")
            results << payment.id
          rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotSaved
            results << nil
          end
        end
      end
    end
    2.times { gate << true }
    threads.each(&:value)
    assert_equal 1, 2.times.map { results.pop }.compact.size
    assert_equal 1, Payment.where(order_id: order_id).pending_or_open.count
  ensure
    threads&.each(&:join)
    Payment.where(order_id: order_id).delete_all if order_id
    if participant&.persisted?
      ticket_ids = ParticipantTicket.where(participant_id: participant.id).pluck(:id)
      Product.where(productable_type: "ParticipantTicket", productable_id: ticket_ids).delete_all
      ParticipantTicket.where(id: ticket_ids).delete_all
      Order.where(id: order_id).delete_all if order_id
      participant.delete
    end
  end

  test "the checkout payment attempt waits for repricing and snapshots the resulting product amount" do
    participant = participants(:three).dup
    participant.uuid = SecureRandom.uuid
    participant.email = "pricing-race-#{SecureRandom.hex(6)}@example.org"
    participant.egd_pin = nil
    participant.save!

    order_id = participant.order.id
    participant_id = participant.id
    locked = Queue.new
    release = Queue.new
    payment_attempted = Queue.new
    repricing_called = Queue.new
    payment_completed = Queue.new

    repricing_thread = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        Order.find(order_id).with_lock do
          OrderRepricingService.call(order: Order.find(order_id), date: Date.new(2027, 2, 1))
          locked << true
          release.pop
        end
      end
    end

    locked.pop
    payment_thread = Thread.new do
      ActiveRecord::Base.connection_pool.with_connection do
        backend_pid = ActiveRecord::Base.connection.select_value("SELECT pg_backend_pid()")
        payment_attempted << backend_pid

        order = Order.find(order_id)
        controller = OrdersController.new
        controller.instance_variable_set(:@order, order)
        original_call = OrderRepricingService.method(:call)
        OrderRepricingService.define_singleton_method(:call) { |**_arguments| repricing_called << true }
        begin
          payment = order.with_lock do
            OrderRepricingService.call(order: order)
            controller.send(:create_payment_for_order!)
          end
          payment_completed << payment.amount_cents
        ensure
          OrderRepricingService.define_singleton_method(:call, original_call)
        end
      end
    end

    backend_pid = payment_attempted.pop
    ActiveRecord::Base.cache { wait_for_lock_wait(backend_pid) }
    assert repricing_called.empty?, "checkout reached repricing without acquiring the Order lock"
    assert payment_completed.empty?, "checkout completed while repricing held the Order lock"
    release << true

    repricing_thread.value
    payment_thread.value

    assert_equal Product.where(order_id: order_id).pick(:price_cents), payment_completed.pop
  ensure
    release << true if repricing_thread&.alive?
    repricing_thread&.join
    payment_thread&.join
    if participant&.persisted?
      Payment.where(order_id: order_id).delete_all if order_id
      ParticipantTicket.where(participant_id: participant.id).pluck(:id).each do |ticket_id|
        Product.where(productable_type: "ParticipantTicket", productable_id: ticket_id).delete_all
        ParticipantTicket.where(id: ticket_id).delete_all
      end
      Order.where(id: order_id).delete_all if order_id
      Participant.where(id: participant.id).delete_all
    end
  end

  private

  def wait_for_lock_wait(backend_pid)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 5
    loop do
      wait_event_type = ActiveRecord::Base.uncached do
        ActiveRecord::Base.connection.select_value(
          "SELECT wait_event_type FROM pg_stat_activity WHERE pid = #{Integer(backend_pid)}"
        )
      end
      return if wait_event_type == "Lock"
      break if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline

      sleep 0.01
    end

    flunk "checkout thread did not wait on the Order row lock"
  end
end
