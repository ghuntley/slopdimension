defmodule SlopDimension.Media.Supervisor do
  use Supervisor

  def start_link(_), do: Supervisor.start_link(__MODULE__, :ok, name: __MODULE__)

  @impl true
  def init(:ok) do
    children = [
      {Registry, keys: :unique, name: SlopDimension.Media.Registry},
      {DynamicSupervisor, strategy: :one_for_one, name: SlopDimension.Media.ChannelSupervisor},
      SlopDimension.Media.Coordinator
    ]

    Supervisor.init(children, strategy: :rest_for_one)
  end
end
