defmodule SlopDimension.Feeds.Bootstrap do
  use GenServer

  def start_link(_opts), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)
  @impl true
  def init(:ok), do: {:ok, %{}, {:continue, :bootstrap}}
  @impl true
  def handle_continue(:bootstrap, state) do
    if Application.get_env(:slop_dimension, :feeds_enabled, false),
      do: SlopDimension.Feeds.enqueue_poll()

    {:noreply, state}
  end
end
