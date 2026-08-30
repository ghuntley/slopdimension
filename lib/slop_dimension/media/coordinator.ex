defmodule SlopDimension.Media.Coordinator do
  use GenServer

  alias SlopDimension.{Chat, Media}

  def start_link(_), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @impl true
  def init(:ok) do
    Phoenix.PubSub.subscribe(SlopDimension.PubSub, "channels")
    enabled = Media.coordinator_enabled?()
    if enabled, do: send(self(), :reconcile)
    {:ok, %{enabled: enabled}}
  end

  @impl true
  def handle_info(:reconcile, state) do
    Media.ensure_system_cards()
    {:ok, _job} = Oban.insert(SlopDimension.Media.BackfillWorker.new(%{}))
    Enum.each(Chat.list_channels(), &Media.start_channel/1)
    {:noreply, state}
  end

  def handle_info({:channel_created, channel}, %{enabled: enabled} = state) do
    if enabled, do: Media.start_channel(channel)
    {:noreply, state}
  end

  def handle_info({:channel_state, channel}, %{enabled: enabled} = state) do
    if enabled do
      if channel.archived_at,
        do: Media.stop_channel(channel.id),
        else: Media.start_channel(channel)
    end

    {:noreply, state}
  end
end
