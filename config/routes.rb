Rails.application.routes.draw do
  if Rails.env.development?
    mount LetterOpenerWeb::Engine, at: "/letter_opener"
  end

  devise_for :users,
    skip: [:registrations],
    controllers: {
      sessions: "users/sessions",
      confirmations: "users/confirmations",
      passwords: "users/passwords",
      magic_links: "devise/magic_links"
    }

  # Account management (edit/update/delete) without public self-registration.
  # Public sign-up is intentionally disabled; admins invite users instead.
  devise_scope :user do
    resource :registration,
      only: [:edit, :update, :destroy],
      path: "users",
      path_names: { edit: "edit" },
      controller: "users/registrations",
      as: :user_registration
  end

  # Magic-link (passwordless) sign-in: request a link by email
  devise_scope :user do
    get  "users/magic_link/new",  to: "users/magic_links#new",    as: :new_user_magic_link_session
    post "users/magic_link",      to: "users/magic_links#create",  as: :user_magic_link_session
  end

  devise_scope :user do
    post "/participants/:participant_id/resend_confirmation", to: "users/confirmations#resend_registration", as: :resend_registration_confirmation
  end

  # Allow newly confirmed registration users to skip setting a password and go
  # straight to their registrations, relying on magic-link sign-in in future.
  devise_scope :user do
    post "users/skip_password", to: "users/registrations#skip_password", as: :skip_user_password
  end

  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Active Storage routes are drawn here instead of by the engine
  # (config.active_storage.draw_routes is false) so that the unauthenticated
  # POST /rails/active_storage/direct_uploads endpoint, which this application
  # does not use, does not exist. Everything else mirrors the engine defaults.
  scope ActiveStorage.routes_prefix do
    get "/blobs/redirect/:signed_id/*filename" => "active_storage/blobs/redirect#show", as: :rails_service_blob
    get "/blobs/proxy/:signed_id/*filename" => "active_storage/blobs/proxy#show", as: :rails_service_blob_proxy
    get "/blobs/:signed_id/*filename" => "active_storage/blobs/redirect#show"

    get "/representations/redirect/:signed_blob_id/:variation_key/*filename" => "active_storage/representations/redirect#show", as: :rails_blob_representation
    get "/representations/proxy/:signed_blob_id/:variation_key/*filename" => "active_storage/representations/proxy#show", as: :rails_blob_representation_proxy
    get "/representations/:signed_blob_id/:variation_key/*filename" => "active_storage/representations/redirect#show"

    get "/disk/:encoded_key/*filename" => "active_storage/disk#show", as: :rails_disk_service
    put "/disk/:encoded_token" => "active_storage/disk#update", as: :update_rails_disk_service
  end

  direct :rails_representation do |representation, options|
    route_for(ActiveStorage.resolve_model_to_route, representation, options)
  end

  resolve("ActiveStorage::Variant") { |variant, options| route_for(ActiveStorage.resolve_model_to_route, variant, options) }
  resolve("ActiveStorage::VariantWithRecord") { |variant, options| route_for(ActiveStorage.resolve_model_to_route, variant, options) }
  resolve("ActiveStorage::Preview") { |preview, options| route_for(ActiveStorage.resolve_model_to_route, preview, options) }

  direct :rails_blob do |blob, options|
    route_for(ActiveStorage.resolve_model_to_route, blob, options)
  end

  resolve("ActiveStorage::Blob")       { |blob, options| route_for(ActiveStorage.resolve_model_to_route, blob, options) }
  resolve("ActiveStorage::Attachment") { |attachment, options| route_for(ActiveStorage.resolve_model_to_route, attachment.blob, options) }

  direct :rails_storage_proxy do |model, options|
    expires_in = options.delete(:expires_in) { ActiveStorage.urls_expire_in }
    expires_at = options.delete(:expires_at)

    if model.respond_to?(:signed_id)
      route_for(
        :rails_service_blob_proxy,
        model.signed_id(expires_in: expires_in, expires_at: expires_at),
        model.filename,
        options
      )
    else
      route_for(
        :rails_blob_representation_proxy,
        model.blob.signed_id(expires_in: expires_in, expires_at: expires_at),
        model.variation.key,
        model.blob.filename,
        options
      )
    end
  end

  direct :rails_storage_redirect do |model, options|
    expires_in = options.delete(:expires_in) { ActiveStorage.urls_expire_in }
    expires_at = options.delete(:expires_at)

    if model.respond_to?(:signed_id)
      route_for(
        :rails_service_blob,
        model.signed_id(expires_in: expires_in, expires_at: expires_at),
        model.filename,
        options
      )
    else
      route_for(
        :rails_blob_representation,
        model.blob.signed_id(expires_in: expires_in, expires_at: expires_at),
        model.variation.key,
        model.blob.filename,
        options
      )
    end
  end

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  # Render dynamic PWA files from app/views/pwa/* (remember to link manifest in application.html.erb)
  # get "manifest" => "rails/pwa#manifest", as: :pwa_manifest
  # get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker

  get "newsletter/test_preview/:token", to: "newsletters#test_preview", as: :test_newsletter_preview
  get "newsletter/test_unsubscribe/:token", to: "newsletters#test_unsubscribe", as: :test_newsletter_unsubscribe
  delete "newsletter/test_unsubscribe/:token", to: "newsletters#destroy_test_unsubscribe", as: :destroy_test_newsletter_unsubscribe

  resources :articles
  resources :newsletters, only: [:show, :new, :create, :edit, :update], path: "newsletter" do
    member do
      get :preview
      get :confirm_send
      post :send, action: :send_newsletter
    end
  end
  resources :events do
    resources :event_registrations, only: [:new, :create, :destroy]
  end
  resources :notices, except: [:show] do
    member do
      patch :deactivate
      patch :reactivate
    end
  end
  get "schedule" => "schedule#index", as: :schedule
  resources :calendar_events, except: [:index] do
    collection do
      get :day
      get :week
      get :two_weeks
      get :three_weeks
      get :list
    end
  end
  resources :event_groups, except: [:show]
  resources :pages, param: :slug
  resources :participants, only: [:index, :new, :create, :show, :edit, :update] do
    collection do
      get :egd_search
      get :egd_registered
      post :email_registered
      get :alter_registration
      get :mine
    end
    member do
    end
    resource :payment, only: [:new, :create], controller: "payments"
  end
  get "/friends", to: "friends#show", as: :friends
  resource :historical_order_correction_notice, only: [:destroy]
  get "/my-donations-and-memberships", to: "friends_purchases#index", as: :friends_purchases
  resources :donations, only: [:show]
  resources :friend_memberships, only: [:show]
  resources :payments, only: [] do
    collection do
      post :webhook
      get :success
    end
  end
  resource :order, only: [:show], controller: "orders" do
    get :new_participant
    post :friends_prompt
    get :new_donation, to: "friends_products#new_donation"
    post :create_donation, to: "friends_products#create_donation"
    get :new_membership, to: "friends_products#new_membership"
    post :create_membership, to: "friends_products#create_membership"
    get :edit_product
    patch :update_product
    post :add_participant
    delete :remove_product
    delete :empty
    post :submit
    delete :cancel
  end
  post "orders/dismiss_outstanding_notification", to: "orders#dismiss_outstanding_notification", as: :dismiss_outstanding_notification
  get "orders", to: "orders#index", as: :submitted_orders
  get "orders/:id", to: "orders#show_submitted", as: :submitted_order
  post "orders/:id/pay", to: "orders#pay_submitted", as: :pay_submitted_order
  resources :participant_tickets, only: [:show]
  resources :hostel_bookings, only: [:index, :new, :create, :show, :edit, :update, :destroy] do
    member do
      post :pay
    end
  end
  resources :users, only: [:index, :edit, :update]
  get "users/invite", to: "users#invite", as: :invite_user
  post "users/invite", to: "users#send_invitation", as: :send_invitation_user
  get "newsletter", to: "newsletter_subscriptions#new", as: :newsletter_signup
  resources :newsletter_subscriptions, only: [:index, :create, :edit, :update]
  get "newsletter/unsubscribe/:token", to: "newsletter_subscriptions#unsubscribe", as: :unsubscribe_newsletter
  delete "newsletter/unsubscribe/:token", to: "newsletter_subscriptions#destroy", as: :destroy_unsubscribe_newsletter
  resources :menus do
    resources :menu_items
  end

  get "search", to: "search#index", as: :search

  namespace :tinymce do
    resources :images, only: [:create]
  end

  get "dashboard", to: "dashboard#index", as: :dashboard
  resources :sponsors, except: [:show]

  namespace :admin do
    resources :donations, only: [:show]
    resources :friend_memberships, only: [:show]
    resources :users, only: [:show]
    resources :articles, only: [:index]
    resources :participant_tickets, only: [:show]
    resources :participants, only: [:index, :show, :edit, :update, :destroy] do
      post :add_payment, on: :member
      patch "friend_memberships/:membership_id/recognition", to: "friends_recognitions#update_membership", on: :member, as: :friend_membership_recognition
      patch "donations/:donation_id/recognition", to: "friends_recognitions#update_donation", on: :member, as: :donation_recognition
      collection do
        post :sync_egd
      end
    end
    resources :payments, only: [:index, :show, :edit, :update] do
      post :simulate_webhook, on: :member
    end
    resources :orders, only: [:index, :show, :new, :create, :edit, :update] do
      get :new_donation, to: "friends_products#new_donation", on: :member
      post :create_donation, to: "friends_products#create_donation", on: :member
      get :new_membership, to: "friends_products#new_membership", on: :member
      post :create_membership, to: "friends_products#create_membership", on: :member
      get :owners, on: :collection
      member do
        get :history
        patch :cancel
        patch :submit
        delete :remove_product
        delete :discard
        get :participants
        post :add_participant
        get :new_participant
        delete :empty
      end
      resources :participants, only: [:new, :create], controller: "order_participants"
      resources :products, only: [:edit, :update], controller: "order_products" do
        resources :adjustments, only: [:new, :create], controller: "product_adjustments" do
          post :preview, on: :collection
          get :preview, action: :return_to_order, as: nil, on: :collection
        end
      end
      resources :payments, only: [:new, :create], controller: "order_payments"
      resource :historical_order_settlement, only: [:new, :create], controller: "historical_order_settlements"
      resources :hostel_bookings, only: [:new, :create, :edit, :update], controller: "order_hostel_bookings"
    end
    resources :hostel_bookings, only: [:index, :show]
    resources :settlements, only: [:index, :show] do
      collection do
        post :sync
      end
      member do
        post :resync
      end
    end
  end

  # Flyers were printed with URLs missing the /pages prefix, so keep those
  # shortcuts working by redirecting them to the real page URLs.
  %w[cns cnt jp kr].each do |slug|
    get slug, to: redirect("/pages/#{slug}")
  end

  root "home#index"
end
