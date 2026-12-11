class FriendsController < ApplicationController
  skip_before_action :authenticate_user!, only: :show

  def show
    head :not_found unless friends_visible?
  end
end
