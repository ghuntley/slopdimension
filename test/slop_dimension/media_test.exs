defmodule SlopDimension.MediaTest do
  use SlopDimension.DataCase, async: true
  use Oban.Testing, repo: SlopDimension.Repo

  alias SlopDimension.{Chat, Media}
  alias SlopDimension.Media.EncodeWorker
  alias SlopDimension.Media.MessageMedia

  test "creating a message atomically creates media and an encode job" do
    {:ok, channel} = Chat.create_channel(%{name: "Media room"})
    {:ok, message} = Chat.create_message(channel, "visitor", %{nickname: "Guest", body: "hello"})

    assert %{state: "pending", channel_id: channel_id} = Media.get_by_message(message.id)
    assert channel_id == channel.id
    assert_enqueued(worker: EncodeWorker, args: %{message_id: message.id})
  end

  test "backfill is idempotent" do
    {:ok, channel} = Chat.create_channel(%{name: "Backfill room"})
    {:ok, message} = Chat.create_message(channel, "visitor", %{nickname: "Guest", body: "hello"})

    assert :ok = Media.backfill()
    assert :ok = Media.backfill()

    assert SlopDimension.Repo.aggregate(
             from(media in MessageMedia, where: media.channel_id == ^channel.id),
             :count,
             :id
           ) == 1

    assert Media.get_by_message(message.id)
  end

  test "backfill queues an encoding upgrade for an outdated archive" do
    {:ok, channel} = Chat.create_channel(%{name: "Upgrade room"})
    {:ok, message} = Chat.create_message(channel, "visitor", %{nickname: "Guest", body: "hello"})

    Media.get_by_message(message.id)
    |> MessageMedia.changeset(%{encoding_version: Media.encoding_version() - 1})
    |> SlopDimension.Repo.update!()

    SlopDimension.Repo.delete_all(Oban.Job)

    assert :ok = Media.backfill()

    assert_enqueued(
      worker: EncodeWorker,
      args: %{message_id: message.id, encoding_version: Media.encoding_version()}
    )
  end

  test "a later ready clip cannot overtake an earlier pending clip" do
    {:ok, channel} = Chat.create_channel(%{name: "Ordered room"})
    Media.ensure_stream(channel.id)
    {:ok, first} = Chat.create_message(channel, "one", %{nickname: "One", body: "first"})
    {:ok, second} = Chat.create_message(channel, "two", %{nickname: "Two", body: "second"})

    Media.get_by_message(second.id)
    |> MessageMedia.changeset(%{state: "ready", relative_path: "channels/x.mp4"})
    |> SlopDimension.Repo.update!()

    assert is_nil(Media.next_for_delivery(channel.id))

    failed =
      Media.get_by_message(first.id)
      |> MessageMedia.changeset(%{state: "failed"})
      |> SlopDimension.Repo.update!()

    assert Media.next_for_delivery(channel.id).id == failed.id
  end

  test "historical replay shuffles the full visible channel catalog without early repeats" do
    {:ok, channel} = Chat.create_channel(%{name: "Replay room"})
    Media.ensure_stream(channel.id)

    media =
      for number <- 1..4 do
        {:ok, message} =
          Chat.create_message(channel, "visitor-#{number}", %{
            nickname: "Guest",
            body: "message #{number}"
          })

        ready = ready_media(message)
        assert Media.next_for_delivery(channel.id).id == ready.id
        assert {:ok, _stream} = Media.mark_delivered(channel.id, message.id)
        ready
      end

    first_cycle =
      for _ <- media do
        {candidate, cycle} = Media.next_for_replay(channel.id)
        assert {:ok, _stream} = Media.mark_replayed(channel.id, candidate.id, cycle)
        candidate
      end

    assert MapSet.new(Enum.map(first_cycle, & &1.id)) == MapSet.new(Enum.map(media, & &1.id))
    delivered_cursor = Media.ensure_stream(channel.id).last_delivered_message_id

    {next_cycle, _cycle} = Media.next_for_replay(channel.id)
    refute next_cycle.id == List.last(first_cycle).id
    assert Media.ensure_stream(channel.id).last_delivered_message_id == delivered_cursor
  end

  test "a single historical clip repeats across persisted cycles" do
    {:ok, channel} = Chat.create_channel(%{name: "Single replay room"})
    Media.ensure_stream(channel.id)
    {:ok, message} = Chat.create_message(channel, "solo", %{nickname: "Guest", body: "solo"})
    media = ready_media(message)
    assert {:ok, _stream} = Media.mark_delivered(channel.id, message.id)

    {first, first_cycle} = Media.next_for_replay(channel.id)
    assert first.id == media.id
    assert {:ok, _stream} = Media.mark_replayed(channel.id, first.id, first_cycle)

    {second, second_cycle} = Media.next_for_replay(channel.id)
    assert second.id == media.id
    assert second_cycle == first_cycle + 1
  end

  test "a stream initialized over an existing archive treats all generated media as history" do
    {:ok, channel} = Chat.create_channel(%{name: "Existing archive replay room"})

    {:ok, first_message} =
      Chat.create_message(channel, "existing-one", %{nickname: "Guest", body: "existing one"})

    {:ok, second_message} =
      Chat.create_message(channel, "existing-two", %{nickname: "Guest", body: "existing two"})

    first_media = ready_media(first_message)
    second_media = ready_media(second_message)

    stream = Media.ensure_stream(channel.id)
    assert stream.last_delivered_message_id == second_message.id
    assert is_nil(Media.next_for_delivery(channel.id))

    replayed =
      for _ <- 1..2 do
        {candidate, cycle} = Media.next_for_replay(channel.id)
        assert {:ok, _stream} = Media.mark_replayed(channel.id, candidate.id, cycle)
        candidate.id
      end

    assert MapSet.new(replayed) == MapSet.new([first_media.id, second_media.id])
  end

  test "a newly delivered live clip waits for the following historical cycle" do
    {:ok, channel} = Chat.create_channel(%{name: "Deferred live replay room"})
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

    {first, cycle} = Media.next_for_replay(channel.id)
    assert {:ok, _stream} = Media.mark_replayed(channel.id, first.id, cycle)

    {:ok, live_message} =
      Chat.create_message(channel, "live", %{nickname: "Guest", body: "new live clip"})

    live_media = ready_media(live_message)
    assert {:ok, _stream} = Media.mark_delivered(channel.id, live_message.id)

    {remaining, ^cycle} = Media.next_for_replay(channel.id)
    assert remaining.id in Enum.map(historical, & &1.id)
    refute remaining.id == first.id
    refute remaining.id == live_media.id
    assert {:ok, _stream} = Media.mark_replayed(channel.id, remaining.id, cycle)

    next_cycle_ids =
      for _ <- 1..3 do
        {candidate, next_cycle} = Media.next_for_replay(channel.id)
        assert {:ok, _stream} = Media.mark_replayed(channel.id, candidate.id, next_cycle)
        candidate.id
      end

    assert MapSet.new(next_cycle_ids) ==
             MapSet.new([live_media.id | Enum.map(historical, & &1.id)])
  end

  test "replay excludes other channels and moderated media" do
    {:ok, channel} = Chat.create_channel(%{name: "Isolated replay room"})
    {:ok, other_channel} = Chat.create_channel(%{name: "Other replay room"})
    Media.ensure_stream(channel.id)
    Media.ensure_stream(other_channel.id)

    {:ok, visible_message} =
      Chat.create_message(channel, "visible", %{nickname: "Guest", body: "visible"})

    {:ok, hidden_message} =
      Chat.create_message(channel, "hidden", %{nickname: "Guest", body: "hidden"})

    {:ok, other_message} =
      Chat.create_message(other_channel, "other", %{nickname: "Guest", body: "other"})

    visible = ready_media(visible_message)
    hidden = ready_media(hidden_message)
    _other = ready_media(other_message)

    assert {:ok, _stream} = Media.mark_delivered(channel.id, visible_message.id)
    assert {:ok, _stream} = Media.mark_delivered(channel.id, hidden_message.id)
    assert {:ok, _stream} = Media.mark_delivered(other_channel.id, other_message.id)

    hidden
    |> MessageMedia.changeset(%{state: "hidden", hidden_at: DateTime.utc_now(:second)})
    |> SlopDimension.Repo.update!()

    {candidate, _cycle} = Media.next_for_replay(channel.id)
    assert candidate.id == visible.id
    assert candidate.channel_id == channel.id
  end

  defp ready_media(message) do
    message.id
    |> Media.get_by_message()
    |> MessageMedia.changeset(%{
      state: "ready",
      relative_path: "channels/#{message.channel_id}/#{message.id}.mp4"
    })
    |> SlopDimension.Repo.update!()
  end
end
