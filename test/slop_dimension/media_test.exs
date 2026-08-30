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
    assert SlopDimension.Repo.aggregate(SlopDimension.Media.MessageMedia, :count, :id) == 1
    assert Media.get_by_message(message.id)
  end

  test "a later ready clip cannot overtake an earlier pending clip" do
    {:ok, channel} = Chat.create_channel(%{name: "Ordered room"})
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
end
