defmodule SlopDimensionWeb.Router do
  use SlopDimensionWeb, :router

  import SlopDimensionWeb.AdminAuth
  import SlopDimensionWeb.UserAuth

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {SlopDimensionWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug SlopDimensionWeb.VisitorIdentity
    plug :fetch_current_scope_for_admin
    plug :fetch_current_scope_for_user
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  pipeline :public_media do
    plug :accepts, ["html"]
    plug :put_secure_browser_headers
  end

  pipeline :webrtc_media do
    plug :put_secure_browser_headers
  end

  scope "/", SlopDimensionWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :user_required, on_mount: [{SlopDimensionWeb.UserLiveAuth, :require_user}] do
      live "/channels/new", ChannelNewLive, :new
    end
  end

  scope "/", SlopDimensionWeb do
    pipe_through :webrtc_media

    match :*, "/media/webrtc/*path", WebRTCProxyController, :show
  end

  scope "/", SlopDimensionWeb do
    pipe_through :browser

    live_session :public, on_mount: [{SlopDimensionWeb.UserLiveAuth, :mount}] do
      live "/", ChannelIndexLive, :index
      live "/channels/:slug", ChannelLive, :show
    end

    get "/profile", ProfileController, :edit
    put "/profile", ProfileController, :update
    get "/account", UserSessionController, :new
    post "/account", UserSessionController, :create
    get "/account/magic/:token", UserSessionController, :confirm
    delete "/account/logout", UserSessionController, :delete
  end

  scope "/", SlopDimensionWeb do
    pipe_through :public_media

    get "/media/hls/*path", MediaProxyController, :show
  end

  # Other scopes may use custom stacks.
  # scope "/api", SlopDimensionWeb do
  #   pipe_through :api
  # end

  # Enable LiveDashboard in development
  if Application.compile_env(:slop_dimension, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through [:browser, :require_authenticated_admin]

      live_dashboard "/dashboard", metrics: SlopDimensionWeb.Telemetry
    end
  end

  scope "/admin", SlopDimensionWeb do
    pipe_through [:browser]
    get "/login", AdminSessionController, :new
    post "/login", AdminSessionController, :create
    delete "/logout", AdminSessionController, :delete
  end

  scope "/admin", SlopDimensionWeb do
    pipe_through [:browser, :require_authenticated_admin]

    live_session :admin_required, on_mount: [{SlopDimensionWeb.AdminLiveAuth, :require_admin}] do
      live "/", AdminLive, :index
      live "/channels", AdminLive, :channels
      live "/bans", AdminLive, :bans
      live "/admins", AdminLive, :admins
      live "/audit", AdminLive, :audit
      live "/media", AdminLive, :media
      live "/moderation", AdminLive, :moderation
    end

    get "/media/:id", MediaArchiveController, :show
  end
end
