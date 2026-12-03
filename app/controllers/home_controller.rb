class HomeController < ApplicationController
  skip_before_action :authenticate_user!, only: [:index]

  def index
    @notices = Notice.active.order(created_at: :desc, id: :desc).load
    @recent_articles = Article.with_attached_main_image.order(created_at: :desc).limit(3).includes(:user)
    participants = Participant.includes(:user, participant_tickets: { product: { order: [:payments, :products] } })
      .order(created_at: :desc, id: :desc)
    @recent_participants = OrderedBatchFilter.call(participants, limit: 10) do |participant|
      participant.status.in?(%w[email_confirmed paid])
    end
    @sponsors = Sponsor.with_attached_logo.joins(:logo_attachment).order(:name).load
  end
end
