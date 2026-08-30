defmodule SlopDimension.Media.ChannelActor do
  use GenServer

  alias SlopDimension.Media
  alias SlopDimension.Media.MessageMedia

  @system_card_duration_ms 5_000

  def child_spec(channel) do
    %{
      id: {__MODULE__, channel.id},
      start: {__MODULE__, :start_link, [channel]},
      restart: :transient
    }
  end

  def start_link(channel), do: GenServer.start_link(__MODULE__, channel, name: via(channel.id))
  def notify(channel_id), do: GenServer.cast(via(channel_id), :drain)
  def via(channel_id), do: {:via, Registry, {SlopDimension.Media.Registry, channel_id}}

  @impl true
  def init(channel) do
    Phoenix.PubSub.subscribe(SlopDimension.PubSub, Media.topic(channel.id))
    Media.clear_playback(channel.id)
    send(self(), :connect_publisher)

    {:ok,
     %{
       channel: channel,
       publisher_handle: nil,
       publisher_monitor: nil,
       current: nil,
       publisher: SlopDimension.Media.Publisher.module()
     }}
  end

  @impl true
  def handle_info(:connect_publisher, %{publisher_handle: nil} = state) do
    case state.publisher.start_channel(self(), Media.publish_url(state.channel)) do
      {:ok, handle} ->
        monitor = if is_pid(handle), do: Process.monitor(handle)
        send(self(), :drain)
        {:noreply, %{state | publisher_handle: handle, publisher_monitor: monitor}}

      {:error, reason} ->
        reconnect_after_error(state, reason)
    end
  end

  def handle_info(:connect_publisher, state), do: {:noreply, state}

  def handle_info(:drain, %{publisher_handle: handle, current: nil} = state)
      when not is_nil(handle) do
    case Media.next_for_delivery(state.channel.id) do
      %MessageMedia{} = media ->
        publish(media, :live, state)

      nil ->
        case Media.next_for_replay(state.channel.id) do
          {%MessageMedia{} = media, replay_cycle} ->
            publish(media, {:history, replay_cycle}, state)

          nil ->
            publish_idle(state)
        end
    end
  end

  def handle_info(:drain, state), do: {:noreply, state}

  def handle_info(
        {:media_hidden, media},
        %{current: {:live, playback_ref, %MessageMedia{} = current}} = state
      )
      when media.message_id == current.message_id do
    state.publisher.interrupt(state.publisher_handle, playback_ref)
    Media.mark_delivered(state.channel.id, media.message_id)
    send(self(), :drain)
    {:noreply, %{state | current: nil}}
  end

  def handle_info(
        {:media_hidden, media},
        %{current: {:history, playback_ref, %MessageMedia{} = current, _cycle}} = state
      )
      when media.message_id == current.message_id do
    state.publisher.interrupt(state.publisher_handle, playback_ref)
    Media.clear_playback(state.channel.id)
    send(self(), :drain)
    {:noreply, %{state | current: nil}}
  end

  def handle_info({:media_hidden, _media}, state), do: {:noreply, state}

  def handle_info({:media_ready, _media}, %{current: {:idle, playback_ref}} = state) do
    state.publisher.interrupt(state.publisher_handle, playback_ref)
    send(self(), :drain)
    {:noreply, %{state | current: nil}}
  end

  def handle_info({:media_ready, _media}, state), do: {:noreply, state}

  def handle_info(
        {:media_publisher, handle, {:clip_complete, playback_ref}},
        %{publisher_handle: handle, current: {:live, playback_ref, media}} = state
      ) do
    Media.mark_delivered(state.channel.id, media.message_id)
    send(self(), :drain)
    {:noreply, %{state | current: nil}}
  end

  def handle_info(
        {:media_publisher, handle, {:clip_complete, playback_ref}},
        %{publisher_handle: handle, current: {:history, playback_ref, media, replay_cycle}} =
          state
      ) do
    Media.mark_replayed(state.channel.id, media.id, replay_cycle)
    send(self(), :drain)
    {:noreply, %{state | current: nil}}
  end

  def handle_info(
        {:media_publisher, handle, {:clip_complete, playback_ref}},
        %{publisher_handle: handle, current: {:idle, playback_ref}} = state
      ) do
    send(self(), :drain)
    {:noreply, %{state | current: nil}}
  end

  def handle_info(
        {:media_publisher, handle, {:clip_failed, playback_ref, reason}},
        %{publisher_handle: handle, current: current} = state
      ) do
    if playback_ref == current_playback_ref(current) do
      handle_clip_failure(current, reason, state)
    else
      {:noreply, state}
    end
  end

  def handle_info(
        {:media_publisher, handle, {:stream_failed, reason}},
        %{publisher_handle: handle} = state
      ) do
    demonitor(state.publisher_monitor)
    Media.mark_stream_error(state.channel.id, "publisher stream failed: #{inspect(reason)}")
    Process.send_after(self(), :connect_publisher, 2_000)
    {:noreply, %{state | publisher_handle: nil, publisher_monitor: nil, current: nil}}
  end

  def handle_info({:media_publisher, _stale_handle, _event}, state), do: {:noreply, state}

  def handle_info(
        {:DOWN, monitor, :process, handle, reason},
        %{publisher_handle: handle, publisher_monitor: monitor} = state
      ) do
    Media.mark_stream_error(state.channel.id, "publisher process failed: #{inspect(reason)}")
    Process.send_after(self(), :connect_publisher, 2_000)

    {:noreply, %{state | publisher_handle: nil, publisher_monitor: nil, current: nil}}
  end

  def handle_info({:DOWN, _monitor, :process, _handle, _reason}, state), do: {:noreply, state}

  @impl true
  def handle_cast(:drain, %{publisher_handle: handle, current: nil} = state)
      when not is_nil(handle) do
    send(self(), :drain)
    {:noreply, state}
  end

  def handle_cast(:drain, state), do: {:noreply, state}

  defp publish(media, kind, state) do
    path_result =
      if media.state == "failed",
        do: {:ok, Media.system_card_path(:failure)},
        else: SlopDimension.Media.Storage.absolute_path(media.relative_path)

    with {:ok, path} <- path_result,
         true <- File.regular?(path) do
      duration_ms =
        if media.state == "failed",
          do: @system_card_duration_ms,
          else: media.duration_ms || @system_card_duration_ms

      start_playback(media, kind, path, duration_ms, state)
    else
      _ -> unavailable_media(media, kind, state)
    end
  end

  defp start_playback(media, kind, path, duration_ms, state) do
    playback_ref = make_ref()

    case state.publisher.play(state.publisher_handle, playback_ref, path, duration_ms) do
      :ok ->
        playback_kind = if kind == :live, do: :live, else: :history
        Media.mark_playing(state.channel.id, playback_kind, media, duration_ms)

        current =
          case kind do
            :live -> {:live, playback_ref, media}
            {:history, replay_cycle} -> {:history, playback_ref, media, replay_cycle}
          end

        {:noreply, %{state | current: current}}

      {:error, reason} ->
        playback_error(state, reason)
    end
  end

  defp unavailable_media(media, {:history, replay_cycle}, state) do
    Media.defer_replay(
      state.channel.id,
      media.id,
      replay_cycle,
      "historical archive file unavailable"
    )

    Process.send_after(self(), :drain, 500)
    {:noreply, state}
  end

  defp unavailable_media(_media, :live, state) do
    Media.mark_stream_error(state.channel.id, "archive file unavailable")
    Process.send_after(self(), :drain, 2_000)
    {:noreply, state}
  end

  defp publish_idle(state) do
    playback_ref = make_ref()

    case state.publisher.play(
           state.publisher_handle,
           playback_ref,
           Media.system_card_path(:idle),
           @system_card_duration_ms
         ) do
      :ok ->
        Media.mark_playing(state.channel.id, :idle, nil, @system_card_duration_ms)
        {:noreply, %{state | current: {:idle, playback_ref}}}

      {:error, reason} ->
        playback_error(state, reason)
    end
  end

  defp handle_clip_failure({:history, _ref, media, replay_cycle}, reason, state) do
    Media.defer_replay(
      state.channel.id,
      media.id,
      replay_cycle,
      "historical feeder failed: #{inspect(reason)}"
    )

    Process.send_after(self(), :drain, 500)
    {:noreply, %{state | current: nil}}
  end

  defp handle_clip_failure(_current, reason, state) do
    Media.mark_stream_error(state.channel.id, "clip feeder failed: #{inspect(reason)}")
    Process.send_after(self(), :drain, 2_000)
    {:noreply, %{state | current: nil}}
  end

  defp current_playback_ref({:live, playback_ref, _media}), do: playback_ref
  defp current_playback_ref({:history, playback_ref, _media, _cycle}), do: playback_ref
  defp current_playback_ref({:idle, playback_ref}), do: playback_ref
  defp current_playback_ref(_current), do: nil

  defp reconnect_after_error(state, reason) do
    Media.mark_stream_error(state.channel.id, "publisher failed: #{inspect(reason)}")
    Process.send_after(self(), :connect_publisher, 2_000)
    {:noreply, state}
  end

  defp playback_error(state, reason) do
    Media.mark_stream_error(state.channel.id, "publisher failed: #{inspect(reason)}")
    Process.send_after(self(), :drain, 2_000)
    {:noreply, %{state | current: nil}}
  end

  defp demonitor(nil), do: :ok

  defp demonitor(monitor) do
    Process.demonitor(monitor, [:flush])
    :ok
  end

  @impl true
  def terminate(_reason, %{publisher_handle: handle, publisher: publisher})
      when not is_nil(handle) do
    publisher.stop(handle)
    :ok
  end

  def terminate(_reason, _state), do: :ok
end
