defmodule SlopDimension.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      SlopDimensionWeb.Telemetry,
      SlopDimension.Repo,
      {DNSCluster, query: Application.get_env(:slop_dimension, :dns_cluster_query) || :ignore},
      {Phoenix.PubSub, name: SlopDimension.PubSub},
      SlopDimensionWeb.Presence,
      SlopDimension.Moderation.RateLimiter,
      SlopDimension.Moderation.ClassifierStats,
      SlopDimension.Jido,
      SlopDimension.Media.StorageGuard,
      {Oban, Application.fetch_env!(:slop_dimension, Oban)},
      SlopDimension.Feeds.Bootstrap,
      SlopDimension.Media.Supervisor,
      # Start a worker by calling: SlopDimension.Worker.start_link(arg)
      # {SlopDimension.Worker, arg},
      # Start to serve requests, typically the last entry
      SlopDimensionWeb.Endpoint
    ]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: SlopDimension.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    SlopDimensionWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
