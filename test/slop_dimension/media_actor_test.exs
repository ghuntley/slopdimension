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

  test "more than one hundred channel actors remain independently registered" do
    channels =
      for number <- 1..101 do
        {:ok, channel} = Chat.create_channel(%{name: "Actor room #{number}"})
        assert {:ok, _pid} = Media.start_channel(channel)
        channel
      end

    assert Registry.count(SlopDimension.Media.Registry) == 101

    Enum.each(channels, fn channel ->
      assert [{pid, _}] = Registry.lookup(SlopDimension.Media.Registry, channel.id)
      assert Process.alive?(pid)
      assert %{port: {_handle, :idle}} = :sys.get_state(pid, 5_000)
    end)

    Enum.each(channels, &Media.stop_channel(&1.id))
  end

  test "channel create, archive, and restore control actor lifecycle" do
    admin = SlopDimensionWeb.ConnCase.admin_fixture()
    {:ok, channel} = Chat.create_channel(%{name: "Lifecycle room"})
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

  test "terminal encoding failures publish the neutral failure card" do
    {:ok, channel} = Chat.create_channel(%{name: "Failure card room"})
    Media.ensure_stream(channel.id)
    {:ok, message} = Chat.create_message(channel, "visitor", %{nickname: "Guest", body: "failed"})

    SlopDimension.Media.get_by_message(message.id)
    |> SlopDimension.Media.MessageMedia.changeset(%{state: "failed", last_error: "terminal"})
    |> SlopDimension.Repo.update!()

    assert {:ok, _pid} = Media.start_channel(channel)

    assert_receive {:publisher_started, path, _url, false}, 2_000
    assert path == Media.system_card_path(:failure)
    [{pid, _}] = Registry.lookup(SlopDimension.Media.Registry, channel.id)

    assert %{port: {_handle, {:live, %SlopDimension.Media.MessageMedia{}}}} =
             :sys.get_state(pid, 5_000)

    Media.stop_channel(channel.id)
  end

  test "live media waits for the current replay and history resumes afterward" do
    {:ok, channel} = Chat.create_channel(%{name: "Replay priority room"})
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
    assert_receive {:publisher_started, first_path, _url, false}, 2_000

    %{port: {history_handle, {:history, first_media, _cycle}}} = :sys.get_state(pid, 5_000)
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

    assert %{port: {^history_handle, {:history, ^first_media, _cycle}}} =
             :sys.get_state(pid, 5_000)

    send(pid, {history_handle, {:exit_status, 0}})
    assert_receive {:publisher_started, live_path, _url, false}, 2_000
    assert live_path == media_path(live_media)

    %{port: {live_handle, {:live, ^live_media}}} = :sys.get_state(pid, 5_000)
    send(pid, {live_handle, {:exit_status, 0}})

    assert_receive {:publisher_started, second_live_path, _url, false}, 2_000
    assert second_live_path == media_path(second_live_media)

    %{port: {second_live_handle, {:live, ^second_live_media}}} = :sys.get_state(pid, 5_000)
    send(pid, {second_live_handle, {:exit_status, 0}})

    assert_receive {:publisher_started, resumed_path, _url, false}, 2_000
    refute resumed_path == first_path
    refute resumed_path == live_path
    refute resumed_path == second_live_path
    Media.stop_channel(channel.id)
  end

  test "moderation interrupts active historical replay and removes it from rotation" do
    {:ok, channel} = Chat.create_channel(%{name: "Moderated replay room"})
    Media.ensure_stream(channel.id)

    {:ok, message} =
      Chat.create_message(channel, "history", %{nickname: "Guest", body: "remove me"})

    media = ready_media(message)
    assert {:ok, _stream} = Media.mark_delivered(channel.id, message.id)
    assert {:ok, pid} = Media.start_channel(channel)
    assert_receive {:publisher_started, _history_path, _url, false}, 2_000
    assert %{port: {_handle, {:history, playing, _cycle}}} = :sys.get_state(pid, 5_000)
    assert playing.id == media.id

    assert {:ok, hidden} = Media.hide_message(message.id)
    Media.broadcast_hidden(hidden)

    assert_receive {:publisher_started, idle_path, _url, true}, 2_000
    assert idle_path == Media.system_card_path(:idle)
    assert %{port: {_handle, :idle}} = :sys.get_state(pid, 5_000)
    Media.stop_channel(channel.id)
  end

  test "completed replay progress survives an actor restart" do
    {:ok, channel} = Chat.create_channel(%{name: "Persistent replay room"})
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
    assert_receive {:publisher_started, first_path, _url, false}, 2_000
    %{port: {first_handle, {:history, _first, _cycle}}} = :sys.get_state(pid, 5_000)
    send(pid, {first_handle, {:exit_status, 0}})

    assert_receive {:publisher_started, in_progress_path, _url, false}, 2_000
    refute in_progress_path == first_path
    GenServer.stop(pid, :normal)
    assert {:ok, restarted_pid} = SlopDimension.Media.ChannelActor.start_link(channel)

    assert_receive {:publisher_started, restarted_path, _url, false}, 2_000
    assert restarted_path == in_progress_path
    refute restarted_path == first_path
    GenServer.stop(restarted_pid, :normal)
  end

  defp stop_all_actors do
    pids =
      Registry.select(SlopDimension.Media.Registry, [
        {{:"$1", :"$2", :"$3"}, [], [:"$2"]}
      ])

    Enum.each(pids, fn pid ->
      if Process.alive?(pid) do
        GenServer.stop(pid, :normal)
      end
    end)
  end

  defp settle_actor(channel_id) do
    [{pid, _}] = Registry.lookup(SlopDimension.Media.Registry, channel_id)
    assert %{port: {_handle, :idle}} = :sys.get_state(pid, 5_000)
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
      relative_path: relative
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
      Process.sleep(10)
      eventually(fun, attempts - 1)
    end
  end

  defp restore_env(key, nil), do: Application.delete_env(:slop_dimension, key)
  defp restore_env(key, value), do: Application.put_env(:slop_dimension, key, value)
end
