import Config

# Only in tests, remove the complexity from the password hashing algorithm
config :bcrypt_elixir, :log_rounds, 1

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :slop_dimension, SlopDimension.Repo,
  username: System.get_env("PGUSER", System.get_env("USER", "postgres")),
  hostname: "localhost",
  socket_dir: System.get_env("PGHOST"),
  port: String.to_integer(System.get_env("PGPORT", "5432")),
  database: "slop_dimension_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :slop_dimension, SlopDimensionWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "pGXMFLSW5KDgXfzVqcfUtndJ8Jmiui6qo5ZF2TP7zcjNdiwcdd8FTFwiGuxHyOrL",
  server: false

config :slop_dimension, Oban, testing: :manual

config :slop_dimension,
  feeds_enabled: false,
  media_archive_root: Path.join(System.tmp_dir!(), "slop_dimension_test_media"),
  moderation_classifier: SlopDimension.TestContentClassifier,
  moderation_llm_client: SlopDimension.TestLLMClient,
  storyboard_workflow: SlopDimension.TestStoryboardWriter,
  media_renderer: SlopDimension.TestMediaRenderer,
  user_notifier: SlopDimension.TestUserNotifier

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true
