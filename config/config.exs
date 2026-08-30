# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :slop_dimension, :scopes,
  admin: [
    default: true,
    module: SlopDimension.Accounts.Scope,
    assign_key: :current_scope,
    access_path: [:admin, :id],
    schema_key: :admin_id,
    schema_type: :id,
    schema_table: :admins,
    test_data_fixture: SlopDimension.AccountsFixtures,
    test_setup_helper: :register_and_log_in_admin
  ]

config :slop_dimension,
  ecto_repos: [SlopDimension.Repo],
  generators: [timestamp_type: :utc_datetime],
  ip_hash_secret: System.get_env("IP_HASH_SECRET", "development-only-ip-hash-secret-change-me"),
  media_enabled: false,
  media_encoder_enabled: false,
  media_coordinator_enabled: false,
  media_archive_root: Path.expand("../var/media", __DIR__),
  media_rtsp_publish_base_url:
    "rtsp://encoder:development-only-change-me@127.0.0.1:8554/channels",
  media_rtsp_public_base_url: "rtsp://localhost:8554/channels",
  media_hls_base_path: "/media/hls/channels",
  media_font_path: "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
  media_speech_executable: "espeak-ng",
  reactor_model: "reactor/longlive-v2",
  reactor_python_executable: Path.expand("../.venv/bin/python", __DIR__),
  reactor_renderer_script: Path.expand("../priv/reactor/render_storyboard.py", __DIR__),
  reactor_render_timeout_ms: 300_000,
  storyboard_timeout_ms: 30_000,
  moderation_queue_key: :crypto.hash(:sha256, "development-moderation-queue-key"),
  inference_credential_key: :crypto.hash(:sha256, "development-inference-credential-key"),
  user_notifier: SlopDimension.Accounts.ResendNotifier

config :slop_dimension, SlopDimension.Accounts.ResendNotifier,
  url: "https://api.resend.com/emails",
  api_key: System.get_env("RESEND_API_KEY", ""),
  from: System.get_env("AUTH_EMAIL_FROM", "SlopDimension <auth@example.com>")

config :slop_dimension, SlopDimension.Jido,
  agent_pools: [
    {:content_moderators, SlopDimension.Moderation.ClassifierAgent,
     size: 4, max_overflow: 4, strategy: :fifo, worker_opts: [debug: false]},
    {:video_storyboarders, SlopDimension.Media.StoryboardAgent,
     size: 1, max_overflow: 0, strategy: :fifo, worker_opts: [debug: false]}
  ]

config :slop_dimension, Oban,
  repo: SlopDimension.Repo,
  queues: false

# Configure the endpoint
config :slop_dimension, SlopDimensionWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: SlopDimensionWeb.ErrorHTML, json: SlopDimensionWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: SlopDimension.PubSub,
  live_view: [signing_salt: "v6GPwZgX"]

# Configure LiveView
config :phoenix_live_view,
  # the attribute set on all root tags. Used for Phoenix.LiveView.ColocatedCSS.
  root_tag_attribute: "phx-r"

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  slop_dimension: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.0",
  slop_dimension: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
