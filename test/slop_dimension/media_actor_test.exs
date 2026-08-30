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
    {:ok, message} = Chat.create_message(channel, "visitor", %{nickname: "Guest", body: "failed"})

    SlopDimension.Media.get_by_message(message.id)
    |> SlopDimension.Media.MessageMedia.changeset(%{state: "failed", last_error: "terminal"})
    |> SlopDimension.Repo.update!()

    assert {:ok, _pid} = Media.start_channel(channel)

    assert_receive {:publisher_started, path, _url, false}, 2_000
    assert path == Media.system_card_path(:failure)
    [{pid, _}] = Registry.lookup(SlopDimension.Media.Registry, channel.id)
    assert %{port: {_handle, %SlopDimension.Media.MessageMedia{}}} = :sys.get_state(pid, 5_000)
    Media.stop_channel(channel.id)
  end

  defp stop_all_actors do
    pids =
      Registry.select(SlopDimension.Media.Registry, [
        {{:"$1", :"$2", :"$3"}, [], [:"$2"]}
      ])

    Enum.each(pids, fn pid ->
      if Process.alive?(pid) do
        :sys.get_state(pid, 5_000)
        DynamicSupervisor.terminate_child(SlopDimension.Media.ChannelSupervisor, pid)
      end
    end)
  end

  defp settle_actor(channel_id) do
    [{pid, _}] = Registry.lookup(SlopDimension.Media.Registry, channel_id)
    assert %{port: {_handle, :idle}} = :sys.get_state(pid, 5_000)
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
