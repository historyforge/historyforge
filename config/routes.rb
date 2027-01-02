# frozen_string_literal: true

Rails.application.routes.draw do
  # Keep Active Storage's read routes and Action Text URL helpers. These routes
  # take precedence over both the CMS catch-all and the engine's write routes.
  scope ActiveStorage.routes_prefix do
    deny_upload = ->(_env) { [404, {}, []] }
    post 'direct_uploads', to: deny_upload
    put 'disk/:encoded_token', to: deny_upload
  end

  get '/check.txt', to: proc {[200, {}, ['simple_check']]}

  if Rails.env.test?
    get '/mosaics/tile/185/:z/:x/:y.png', to: ->(_env) {
      [200, { 'content-type' => 'image/png' }, [Rails.root.join('spec/fixtures/files/wms-tile.png').binread]]
    }
  end

  if Rails.env.development?
    redirector = lambda { |params, _req|
      ApplicationController.helpers.asset_path(params[:name].split('-').first + '.map')
    }
    constraint = ->(request) { request.path.ends_with?('.map') }
    get 'assets/*name', to: redirect(redirector), constraints: constraint
  end

  concern :moveable do
    member do
      put :move_up
      put :move_down
      put :move_to_top
      put :move_to_bottom
    end
  end

  concern :census_navigation do
    member do
      get :previous, to: 'census_records/navigation#previous', format: false
      get :return_to_search, to: 'census_records/navigation#return_to_search', format: false
      get :next, to: 'census_records/navigation#next', format: false
    end
  end

  concern :reviewable do
    put :review, on: :member
  end

  root 'home#index'
  get 'search', to: 'global_search#index', as: :global_search
  get 'human-check', to: 'human_checks#show', as: :human_check, format: false, defaults: { format: 'html' }
  post 'human-check', to: 'human_checks#create', format: false, defaults: { format: 'html' }
  get 'sitemap.xml', to: 'sitemaps#index', as: :sitemap, format: false
  get 'sitemap-people-:shard.xml', to: 'sitemaps#people', as: :people_sitemap,
                                 constraints: { shard: /0|[1-9]\d{0,4}/ }, format: false
  get 'sitemap-buildings-:shard.xml', to: 'sitemaps#buildings', as: :buildings_sitemap,
                                    constraints: { shard: /0|[1-9]\d{0,4}/ }, format: false
  get 'sitemap-census-:jurisdiction-:year-:shard.xml', to: 'sitemaps#census', as: :census_sitemap,
      constraints: { jurisdiction: /[a-z0-9]+(?:-[a-z0-9]+)*/, year: /\d{4}/, shard: /0|[1-9]\d{0,14}/ }, format: false
  get 'stats' => 'home#stats'
  get 'search/people' => 'home#search_people', as: 'search_people'
  get 'search/buildings' => 'home#search_buildings', as: 'search_buildings'
  get 'searches/saved/:what' => 'home#saved_searches'

  get '/photos/:id/:style/:device' => 'buildings/photo_variants#show', as: 'photo'

  get '/forge' => 'forge#index', as: 'forge'
  get '/:locality_slug/forge' => 'forge#index', as: 'local_forge'
  get '/kiosk' => 'forge#index', as: 'kiosk', defaults: { kiosk: true }
  get '/:locality_slug/kiosk' => 'forge#index', as: 'local_kiosk', defaults: { kiosk: true }

  devise_for :users,
             path: 'u',
             controllers: { registrations: 'users/registrations',
                            sessions: 'users/sessions',
                            omniauth_callbacks: 'users/omniauth_callbacks' }

  devise_scope :user do
    post 'u/sign_in/new_challenge', to: 'users/sessions#new_challenge', as: :new_user_session_challenge

    post 'u/reauthenticate/new_challenge', to: 'users/reauthentication#new_challenge', as: :new_user_reauthentication_challenge
    post 'u/reauthenticate', to: 'users/reauthentication#reauthenticate', as: :user_reauthentication

    namespace :users do
      resources :passkeys, only: [:index, :create, :destroy] do
        collection do
          post :new_create_challenge
        end
      end
    end
  end

  mount LetterOpenerWeb::Engine, at: '/letter_opener' if Rails.env.development?

  concern :census_directory do
    collection do
      post :columns, to: 'census_records/grid#columns'
      get :advanced_search_filters, to: 'census_records/search_filters#show'
      get :building_autocomplete, to: 'census_records/autocomplete#buildings'
      get :autocomplete, to: 'census_records/autocomplete#index'
      post :bulk_review, to: 'census_records/reviews#bulk_create'
      post :bulk_person_match, to: 'census_records/people#bulk_create'
    end
    member do
      put :reviewed, to: 'census_records/reviews#create'
      put :make_person, to: 'census_records/people#create'
    end
  end

  namespace :cms do
    resources :pages
  end

  get 'buildings.:format', to: 'buildings/exports#index', constraints: { format: /csv/ }
  get 'buildings', to: 'buildings/exports#index', format: false, as: nil,
                   constraints: ->(request) { request.negotiate_mime([Mime[:html], Mime[:csv]]) == Mime[:csv] }

  resources :buildings, controller: 'buildings/main' do
    member do
      get :previous, to: 'buildings/navigation#previous', format: false
      get :return_to_search, to: 'buildings/navigation#return_to_search', format: false
      get :next, to: 'buildings/navigation#next', format: false
    end
    collection do
      get :grid, to: 'buildings/grid#index', defaults: { format: :json }, constraints: { format: /json/ }
      post :columns, to: 'buildings/grid#columns'
      get :autocomplete, to: 'buildings/autocomplete#index'
      get :advanced_search_filters, to: 'buildings/grid#advanced_search_filters'
      get :predecessor_options, to: 'buildings/predecessor_options#index'
      post :bulk_review, to: 'buildings/reviews#bulk_create'
    end
    member do
      put :review, to: 'buildings/reviews#create'
    end
    with_options(concerns: %i[reviewable]) do
      resources :narratives
      resources :photographs
      resources :audios
      resources :videos
    end
    resources :merges, only: %i[new create], controller: 'buildings/merges'
  end
  scope 'forge/buildings', defaults: { format: :json }, constraints: { id: /\d+/, format: /json/ } do
    get '/', to: 'forge/buildings#index', as: :forge_buildings
    get ':id', to: 'forge/buildings#show', as: :forge_building
    get ':id/photos', to: 'forge/building_photos#show', as: :forge_building_photos
    get ':id/address', to: 'forge/buildings#address', as: :forge_building_address
  end
  scope 'forge', module: :forge, as: :forge, defaults: { format: :html },
                 constraints: { id: /[1-9][0-9]*/, format: /html/ } do
    get 'people/:id', to: 'people#show', as: :person
    get 'photographs/:id', to: 'photographs#show', as: :photograph
    get 'people/:person_id/photographs/:id', to: 'photographs#show', as: :person_photograph
    get 'buildings/:building_id/photographs/:id', to: 'photographs#show', as: :building_photograph
    scope 'census/:jurisdiction/:year', constraints: { jurisdiction: /[a-z0-9]+(?:-[a-z0-9]+)*/, year: /\d{4}/ } do
      get ':id', to: 'census_records#show', as: :census_record
      get ':id-:slug', to: 'census_records#show', constraints: { slug: /[a-z0-9]+(?:-[a-z0-9]+)*/ }
    end
  end
  post 'buildings/download.csv', to: 'buildings/exports#index', as: :download_buildings_csv,
                                format: false, defaults: { format: 'csv' }

  # Redirect legacy browser pages before service endpoints and form submissions.
  legacy_html = ->(request) { request.negotiate_mime([Mime[:html], Mime[:json]]) == Mime[:html] }
  legacy_census_redirect = ->(destination, format: nil) do
    redirect(status: :moved_permanently) do |params, request|
      options = params.slice(:jurisdiction, :year, :id).merge(script_name: request.script_name)
      options[:format] = format if format
      path = Rails.application.routes.url_helpers.public_send(destination, **options)
      [path, request.query_string.presence].compact.join('?')
    end
  end

  census_csv = ->(request) { request.negotiate_mime([Mime[:html], Mime[:csv]]) == Mime[:csv] }
  census_record_id = /[1-9][0-9]*/
  scope defaults: { jurisdiction: CensusRegistry::FEDERAL_JURISDICTION },
        constraints: { year: /\d{4}/, id: census_record_id } do
    constraints legacy_html do
      get 'census/search/:year', to: legacy_census_redirect.call(:census_search_path)
      get 'census/summary/:year', to: legacy_census_redirect.call(:census_summary_path)
      get 'census/:year/summary', to: legacy_census_redirect.call(:census_summary_path)
      get 'census/:year', to: legacy_census_redirect.call(:census_records_path)
      get 'census/:year/new', to: legacy_census_redirect.call(:new_census_record_path)
      get 'census/:year/bulk', to: legacy_census_redirect.call(:census_bulk_index_path)
      get 'census/:year/bulk/new', to: legacy_census_redirect.call(:new_census_bulk_path)
      get 'census/:year/bulk/:id', to: legacy_census_redirect.call(:census_bulk_path)
      get 'census/:year/bulk/:id/edit', to: legacy_census_redirect.call(:edit_census_bulk_path)
      get 'census/:year/:id/edit', to: legacy_census_redirect.call(:edit_census_record_path)
      get 'census/:year/:id/previous', to: legacy_census_redirect.call(:previous_census_record_path), format: false
      get 'census/:year/:id/return_to_search', to: legacy_census_redirect.call(:return_to_search_census_record_path), format: false
      get 'census/:year/:id/next', to: legacy_census_redirect.call(:next_census_record_path), format: false
    end
    constraints ->(request) { request.negotiate_mime([Mime[:html]]) == Mime[:html] } do
      get 'census/:year/:id', to: legacy_census_redirect.call(:census_record_path)
    end

    constraints census_csv do
      get 'census/search/:year', to: legacy_census_redirect.call(:census_search_path, format: :csv), as: nil
      get 'census/:year', to: legacy_census_redirect.call(:census_records_path, format: :csv), as: nil
    end

    get 'census/search/:year', to: 'census_records/main#index', as: :legacy_census_search
    get 'census/summary/:year', to: 'census_records/summaries#show', as: :legacy_census_summary
    get 'census/:year/summary', to: 'census_records/summaries#show', as: :legacy_year_census_summary

    resources :bulk, controller: 'census_records/bulk_updates', path: 'census/:year/bulk', as: :legacy_census_bulk
    resources :census_records, controller: 'census_records/main', path: 'census/:year', as: :legacy_census_records,
                               concerns: %i[census_directory census_navigation]
  end

  scope 'census/:jurisdiction/:year', defaults: { jurisdiction: CensusRegistry::FEDERAL_JURISDICTION },
                                    constraints: { jurisdiction: /[a-z0-9]+(?:-[a-z0-9]+)*/, year: /\d{4}/, id: census_record_id } do
    get 'grid', to: 'census_records/grid#index', as: :grid_census_records,
                defaults: { format: :json }, constraints: { format: /json/ }
    constraints census_csv do
      get 'search', to: 'census_records/exports#index', as: nil
      get '/', to: 'census_records/exports#index', as: nil
    end
    get 'search', to: 'census_records/main#index', as: :census_search
    get 'summary', to: 'census_records/summaries#show', as: :census_summary
    post 'search.csv', to: 'census_records/exports#index', format: false, defaults: { format: 'csv' }
    post 'summary.csv', to: 'census_records/summaries#show', format: false, defaults: { format: 'csv' }
    resources :bulk, controller: 'census_records/bulk_updates', as: :census_bulk
    resources :census_records, controller: 'census_records/main', path: '',
                               concerns: %i[census_directory census_navigation]
    get ':id-:slug', to: 'census_records/main#show', as: :slugged_census_record,
                     constraints: { slug: /[a-z0-9]+(?:-[a-z0-9]+)*/ }, format: false
  end

  # Preserve Rails' existing named helpers and polymorphic form routing.
  CensusRegistry.all.each do |definition|
    census_path = "census/#{definition.jurisdiction}/#{definition.year}"
    defaults = { jurisdiction: definition.jurisdiction, year: definition.year }
    if definition.jurisdiction == CensusRegistry::FEDERAL_JURISDICTION
      resources :bulk, controller: 'census_records/bulk_updates', path: "#{census_path}/bulk",
                       as: "census_#{definition.year}_bulk", defaults: defaults, constraints: { id: census_record_id }
    end
    resources :census_records, controller: 'census_records/main', path: census_path,
                               as: definition.route_key, defaults: defaults, constraints: { id: census_record_id },
                               concerns: :census_directory
  end

  resources :volunteer_applications, only: %i[new create index show update] do
    resource :account, only: %i[new create], controller: 'volunteer_accounts'
    get :thank_you, on: :collection
  end

  resources :contacts, only: %i[new create]
  get '/contact' => 'contacts#new'

  resources :document_categories, concerns: %i[moveable] do
    resources :documents, concerns: %i[moveable]
  end

  resources :documents, concerns: %i[moveable]

  resources :flags

  get 'operator_census_activity', to: 'operator_census_activity#show'
  get 'census_coverage', to: 'localities#census_coverages', as: :census_coverages

  resources :localities, concerns: %i[moveable] do
    get :picker, on: :collection, format: false
    put :set, on: :member
    put :reset, on: :collection
    get :census_coverage_import, on: :collection
    post :import_census_coverage, on: :collection
    match :census_coverage_template, on: :collection, via: %i[get post]
    get :census_coverage, on: :member
    patch :update_census_coverage, on: :member
    delete :remove_census_coverage, on: :member
  end

  resources :map_overlays

  namespace :api, defaults: { format: :json } do
    namespace :v1 do
      resources :people, only: %i[index show], constraints: { id: /\d+/, format: /json/ }
      resources :buildings, only: %i[index show], constraints: { id: /\d+/, format: /json/ }
      scope 'census/:jurisdiction/:year', constraints: { jurisdiction: /[a-z0-9]+(?:-[a-z0-9]+)*/, year: /\d{4}/,
                                                         id: census_record_id, format: /json/ } do
        get '/', to: 'census_records#index', as: :census_records
        get ':id', to: 'census_records#show', as: :census_record
      end
    end
  end

  get 'people.:format', to: 'people/exports#index', constraints: { format: /csv/ }
  get 'people', to: 'people/exports#index', format: false, as: nil,
                constraints: ->(request) { request.negotiate_mime([Mime[:html], Mime[:csv]]) == Mime[:csv] }

  resources :people, controller: 'people/main' do
    member do
      get :previous, to: 'people/navigation#previous', format: false
      get :return_to_search, to: 'people/navigation#return_to_search', format: false
      get :next, to: 'people/navigation#next', format: false
    end
    collection do
      get :grid, to: 'people/grid#index', defaults: { format: :json }, constraints: { format: /json/ }
      post :columns, to: 'people/grid#columns'
      get :advanced_search_filters, to: 'people/grid#advanced_search_filters'
      get :autocomplete, to: 'people/autocomplete#index'
    end
    resources :merges, only: %i[new create], controller: 'people/merges'
    with_options(concerns: %i[reviewable]) do
      resources :narratives
      resources :photographs
      resources :audios
      resources :videos
    end
  end
  post 'people/download.csv', to: 'people/exports#index', as: :download_people_csv,
                             format: false, defaults: { format: 'csv' }

  resource :traveling_link, only: %i[create update destroy]

  with_options(concerns: %i[reviewable]) do
    resources :narratives
    resources :photographs
    resources :audios
    resources :videos
  end

  resources :settings, only: %i[index create]

  resources :street_conversions

  resources :users do
    collection do
      get :creator_autocomplete
      get :my_stuff
    end
    member do
      put 'enable'
      put 'disable'
      put 'disable_and_reset'
      put 'mask'
      put :resend_invitation
    end
    resource :user_account
    resources :roles
  end

  resources :user_groups

  resources :vocabularies, only: :index do
    resources :terms do
      get 'peeps/:year' => 'terms#peeps'
      get 'peeps/:year/:page' => 'terms#peeps'
      post :import, on: :collection
    end
  end
  post 'vocabularies/:vocabulary_id/terms/download.csv', to: 'terms#index', as: :download_terms_csv,
                                                       format: false, defaults: { format: 'csv' }

  get 'uploads/pictures/:id/:style/:device' => 'cms/pictures#show', as: 'picture'

  match '*path' => 'cms/pages#show', via: :all, constraints: -> (request) { request.format.html? && request.path != '/routes' }
end
