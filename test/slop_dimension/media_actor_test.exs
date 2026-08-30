defmodule SlopDimension.MediaActorTest do
  use SlopDimension.DataCase, async: false

  alias SlopDimension.{Chat, Media, Moderation}

  setup do
    stop_all_actors()
    File.mkdir_p!(SlopDimension.Media.Storage.root())
    SlopDimension.Media.ensure_system_cards()
    previous_publisher = Application.get_env(:slop_dimension, :media_publisher)
    previous_test_pid = Application.get_env(:slop_dimension, :fake_media_test_pid)
    Application.put_env(:slop_dimension, :media_publisher, SlopDimension.FakeMediaPublisher)
    Application.put_env(:slop_dimension, :fake_media_test_pid, self())

    on_exit(fn ->
      stop_all_actors()
      restore_env(:media_publisher, previous_publisher)
      restore_env(:fake_media_test_pid, previous_test_pid)
    end)

    :ok
  end

  test "more than one hundred channel actors retain one independent publisher each" do
    channels =
      for number <- 1..101 do
        {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Actor room #{number}"})
        assert {:ok, _pid} = Media.start_channel(channel)
        channel
      end

    assert Registry.count(SlopDimension.Media.Registry) == 101

    Enum.each(channels, fn channel ->
      assert [{pid, _}] = Registry.lookup(SlopDimension.Media.Registry, channel.id)
      assert Process.alive?(pid)

      assert %{publisher_handle: handle, current: {:idle, _playback_ref}} =
               :sys.get_state(pid, 5_000)

      refute is_nil(handle)
    end)

    Enum.each(channels, &Media.stop_channel(&1.id))
  end

  test "channel create, archive, and restore control actor lifecycle" do
    admin = SlopDimensionWeb.ConnCase.admin_fixture()
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Lifecycle room"})
    state = %{enabled: true}

    assert {:noreply, ^state} =
             SlopDimension.Media.Coordinator.handle_info({:channel_created, channel}, state)

    assert Registry.lookup(SlopDimension.Media.Registry, channel.id) != []
    settle_actor(channel.id)
    assert {:ok, archived} = Moderation.archive_channel(admin, channel, "Pause feed")

    assert {:noreply, ^state} =
             SlopDimension.Media.Coordinator.handle_info({:channel_state, archived}, state)

    assert eventually(fn -> Registry.lookup(SlopDimension.Media.Registry, channel.id) == [] end)
    assert {:ok, _restored} = Moderation.restore_channel(admin, archived, "Resume feed")

    restored = Chat.get_channel!(channel.id)

    assert {:noreply, ^state} =
             SlopDimension.Media.Coordinator.handle_info({:channel_state, restored}, state)

    assert eventually(fn -> Registry.lookup(SlopDimension.Media.Registry, channel.id) != [] end)
    settle_actor(channel.id)
    assert :ok = Media.stop_channel(channel.id)
  end

  test "terminal encoding failures play the neutral failure card through the channel publisher" do
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Failure card room"})
    Media.ensure_stream(channel.id)
    {:ok, message} = Chat.create_message(channel, "visitor", %{nickname: "Guest", body: "failed"})

    SlopDimension.Media.get_by_message(message.id)
    |> SlopDimension.Media.MessageMedia.changeset(%{state: "failed", last_error: "terminal"})
    |> SlopDimension.Repo.update!()

    assert {:ok, pid} = Media.start_channel(channel)
    {handle, playback_ref, path, 5_000} = assert_play()
    assert path == Media.system_card_path(:failure)

    assert %{
             publisher_handle: ^handle,
             current: {:live, ^playback_ref, %SlopDimension.Media.MessageMedia{}}
           } = :sys.get_state(pid, 5_000)

    Media.stop_channel(channel.id)
  end

  test "live media waits for replay and every transition reuses one publisher handle" do
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Replay priority room"})
    Media.ensure_stream(channel.id)

    historical =
      for number <- 1..2 do
        {:ok, message} =
          Chat.create_message(channel, "history-#{number}", %{
            nickname: "Guest",
            body: "history #{number}"
          })

        media = ready_media(message)
        assert {:ok, _stream} = Media.mark_delivered(channel.id, message.id)
        media
      end

    assert {:ok, pid} = Media.start_channel(channel)
    {handle, history_ref, first_path, _duration} = assert_play()

    %{current: {:history, ^history_ref, first_media, _cycle}} = :sys.get_state(pid, 5_000)
    assert first_media.id in Enum.map(historical, & &1.id)
    assert first_path == media_path(first_media)

    {:ok, live_message} =
      Chat.create_message(channel, "live-one", %{nickname: "Guest", body: "incoming one"})

    live_media = ready_media(live_message)

    {:ok, second_live_message} =
      Chat.create_message(channel, "live-two", %{nickname: "Guest", body: "incoming two"})

    second_live_media = ready_media(second_live_message)
    send(pid, {:media_ready, live_media})
    send(pid, {:media_ready, second_live_media})
    _ = :sys.get_state(pid)
    assert %{current: {:history, ^history_ref, ^first_media, _cycle}} = :sys.get_state(pid)

    complete(pid, handle, history_ref)
    {^handle, live_ref, live_path, _duration} = assert_next_play(handle)
    assert live_path == media_path(live_media)

    complete(pid, handle, live_ref)
    {^handle, second_live_ref, second_live_path, _duration} = assert_next_play(handle)
    assert second_live_path == media_path(second_live_media)

    complete(pid, handle, second_live_ref)
    {^handle, _resumed_ref, resumed_path, _duration} = assert_next_play(handle)
    refute resumed_path in [first_path, live_path, second_live_path]
    refute_received {:publisher_started, _owner, _url, _new_handle}
    Media.stop_channel(channel.id)
  end

  test "moderation interrupts only the feeder and keeps the channel publisher" do
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Moderated replay room"})
    Media.ensure_stream(channel.id)

    {:ok, message} =
      Chat.create_message(channel, "history", %{nickname: "Guest", body: "remove me"})

    media = ready_media(message)
    assert {:ok, _stream} = Media.mark_delivered(channel.id, message.id)
    assert {:ok, pid} = Media.start_channel(channel)
    {handle, history_ref, _history_path, _duration} = assert_play()
    assert %{current: {:history, ^history_ref, playing, _cycle}} = :sys.get_state(pid, 5_000)
    assert playing.id == media.id

    assert {:ok, hidden} = Media.hide_message(message.id)
    Media.broadcast_hidden(hidden)

    assert_receive {:publisher_interrupted, ^handle, ^history_ref}, 2_000
    {^handle, _idle_ref, idle_path, 5_000} = assert_next_play(handle)
    assert idle_path == Media.system_card_path(:idle)
    assert %{publisher_handle: ^handle, current: {:idle, _ref}} = :sys.get_state(pid, 5_000)
    refute_received {:publisher_started, _owner, _url, _new_handle}
    Media.stop_channel(channel.id)
  end

  test "only acknowledged replay progress survives an actor restart" do
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Persistent replay room"})
    Media.ensure_stream(channel.id)

    for number <- 1..2 do
      {:ok, message} =
        Chat.create_message(channel, "persistent-#{number}", %{
          nickname: "Guest",
          body: "persistent #{number}"
        })

      ready_media(message)
      assert {:ok, _stream} = Media.mark_delivered(channel.id, message.id)
    end

    assert {:ok, pid} = SlopDimension.Media.ChannelActor.start_link(channel)
    {handle, first_ref, first_path, _duration} = assert_play()
    complete(pid, handle, first_ref)

    {^handle, _in_progress_ref, in_progress_path, _duration} = assert_next_play(handle)
    refute in_progress_path == first_path
    GenServer.stop(pid, :normal)
    assert {:ok, restarted_pid} = SlopDimension.Media.ChannelActor.start_link(channel)

    {_new_handle, _restarted_ref, restarted_path, _duration} = assert_play()
    assert restarted_path == in_progress_path
    refute restarted_path == first_path
    GenServer.stop(restarted_pid, :normal)
  end

  test "a muxer failure recreates the publisher without acknowledging its clip" do
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Publisher recovery room"})
    assert {:ok, pid} = Media.start_channel(channel)
    {handle, _idle_ref, idle_path, 5_000} = assert_play()

    send(pid, {:media_publisher, handle, {:stream_failed, :connection_lost}})

    {new_handle, _retried_ref, retried_path, 5_000} = assert_play()
    refute new_handle == handle
    assert retried_path == idle_path
    Media.stop_channel(channel.id)
  end

  defp assert_play do
    assert_receive {:publisher_started, _owner, _url, handle}, 3_000
    {^handle, playback_ref, path, duration_ms} = assert_next_play(handle)
    {handle, playback_ref, path, duration_ms}
  end

  defp assert_next_play(handle) do
    assert_receive {:publisher_play, ^handle, playback_ref, path, duration_ms}, 3_000
    {handle, playback_ref, path, duration_ms}
  end

  defp complete(pid, handle, playback_ref) do
    send(pid, {:media_publisher, handle, {:clip_complete, playback_ref}})
  end

  defp stop_all_actors do
    pids =
      Registry.select(SlopDimension.Media.Registry, [
        {{:"$1", :"$2", :"$3"}, [], [:"$2"]}
      ])

    Enum.each(pids, fn pid ->
      if Process.alive?(pid), do: GenServer.stop(pid, :normal)
    end)
  end

  defp settle_actor(channel_id) do
    [{pid, _}] = Registry.lookup(SlopDimension.Media.Registry, channel_id)

    assert eventually(fn ->
             case :sys.get_state(pid, 5_000) do
               %{publisher_handle: handle, current: {:idle, _playback_ref}} ->
                 not is_nil(handle)

               _state ->
                 false
             end
           end)
  end

  defp ready_media(message) do
    relative = "channels/#{message.channel_id}/#{message.id}-actor-test.mp4"
    {:ok, path} = SlopDimension.Media.Storage.absolute_path(relative)
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, "video")

    message.id
    |> Media.get_by_message()
    |> SlopDimension.Media.MessageMedia.changeset(%{
      state: "ready",
      relative_path: relative,
      duration_ms: 4_000
    })
    |> SlopDimension.Repo.update!()
  end

  defp media_path(media) do
    {:ok, path} = SlopDimension.Media.Storage.absolute_path(media.relative_path)
    path
  end

  defp eventually(fun, attempts \\ 50)
  defp eventually(_fun, 0), do: false

  defp eventually(fun, attempts) do
    if fun.() do
      true
    else
      receive do
      after
        10 -> eventually(fun, attempts - 1)
      end
    end
  end

  defp restore_env(key, nil), do: Application.delete_env(:slop_dimension, key)
  defp restore_env(key, value), do: Application.put_env(:slop_dimension, key, value)
end
