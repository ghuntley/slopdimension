defmodule SlopDimension.Media.ChannelActor do
  use GenServer

  alias SlopDimension.Media

  def start_link(channel), do: GenServer.start_link(__MODULE__, channel, name: via(channel.id))
  def notify(channel_id), do: GenServer.cast(via(channel_id), :drain)
  def via(channel_id), do: {:via, Registry, {SlopDimension.Media.Registry, channel_id}}

  @impl true
  def init(channel) do
    Phoenix.PubSub.subscribe(SlopDimension.PubSub, Media.topic(channel.id))
    send(self(), :drain)
    {:ok, %{channel: channel, port: nil, publisher: SlopDimension.Media.Publisher.module()}}
  end

  @impl true
  def handle_info(:drain, %{port: nil} = state) do
    case Media.next_for_delivery(state.channel.id) do
      nil -> publish_idle(state)
      media -> publish(media, state)
    end
  end

  def handle_info(
        {:media_hidden, media},
        %{port: {port, %SlopDimension.Media.MessageMedia{} = current}} = state
      )
      when media.message_id == current.message_id do
    state.publisher.stop(port)
    Media.mark_delivered(state.channel.id, media.message_id)
    send(self(), :drain)
    {:noreply, %{state | port: nil}}
  end

  def handle_info({:media_hidden, _media}, state), do: {:noreply, state}

  def handle_info({:media_ready, _media}, state) do
    state = stop_idle(state)
    send(self(), :drain)
    {:noreply, state}
  end

  def handle_info({port, {:exit_status, status}}, %{port: {port, :idle}} = state) do
    if status != 0,
      do: Media.mark_stream_error(state.channel.id, "idle publisher exited with status #{status}")

    Process.send_after(self(), :drain, 500)
    {:noreply, %{state | port: nil}}
  end

  def handle_info({port, {:exit_status, 0}}, %{port: {port, media}} = state) do
    Media.mark_delivered(state.channel.id, media.message_id)
    send(self(), :drain)
    {:noreply, %{state | port: nil}}
  end

  def handle_info({port, {:exit_status, status}}, %{port: {port, _media}} = state) do
    Media.mark_stream_error(state.channel.id, "publisher exited with status #{status}")
    Process.send_after(self(), :drain, 2_000)
    {:noreply, %{state | port: nil}}
  end

  def handle_info({_stale_port, {:exit_status, _status}}, state), do: {:noreply, state}

  def handle_info({_port, {:data, _output}}, state), do: {:noreply, state}

  @impl true
  def handle_cast(:drain, state) do
    send(self(), :drain)
    {:noreply, state}
  end

  defp publish(media, state) do
    path_result =
      if media.state == "failed",
        do: {:ok, Media.system_card_path(:failure)},
        else: SlopDimension.Media.Storage.absolute_path(media.relative_path)

    with {:ok, path} <- path_result,
         true <- File.regular?(path) do
      url = Media.publish_url(state.channel)

      case state.publisher.start(path, url, false) do
        {:ok, port} ->
          Media.mark_publishing(state.channel.id)
          {:noreply, %{state | port: {port, media}}}

        {:error, reason} ->
          publisher_error(state, reason)
      end
    else
      _ ->
        Media.mark_stream_error(state.channel.id, "archive file unavailable")
        Process.send_after(self(), :drain, 2_000)
        {:noreply, state}
    end
  end

  defp publish_idle(state) do
    case state.publisher.start(
           Media.system_card_path(:idle),
           Media.publish_url(state.channel),
           true
         ) do
      {:ok, port} ->
        Media.mark_idle(state.channel.id)
        {:noreply, %{state | port: {port, :idle}}}

      {:error, reason} ->
        publisher_error(state, reason)
    end
  end

  defp stop_idle(%{port: {port, :idle}} = state) do
    state.publisher.stop(port)
    %{state | port: nil}
  end

  defp stop_idle(state), do: state

  defp publisher_error(state, reason) do
    Media.mark_stream_error(state.channel.id, "publisher failed: #{inspect(reason)}")
    Process.send_after(self(), :drain, 2_000)
    {:noreply, %{state | port: nil}}
  end

  @impl true
  def terminate(_reason, %{port: {port, _current}, publisher: publisher}) do
    publisher.stop(port)
    :ok
  end

  def terminate(_reason, _state), do: :ok
end
