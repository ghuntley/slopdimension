defmodule SlopDimension.Chat do
  import Ecto.Query, warn: false

  alias SlopDimension.Chat.{Channel, Message}
  alias SlopDimension.Media
  alias SlopDimension.Repo

  @history_limit 100

  def list_channels do
    Channel
    |> where([c], is_nil(c.archived_at))
    |> order_by([c], asc: c.name, asc: c.id)
    |> Repo.all()
  end

  def next_public_channel(%Channel{} = channel, direction)
      when direction in [:next, :previous] do
    channels = list_channels()

    case Enum.find_index(channels, &(&1.id == channel.id)) do
      nil -> adjacent_to_archived(channels, channel, direction)
      index -> Enum.at(channels, wrapped_index(index, length(channels), direction))
    end
  end

  def public_channel_number(%Channel{id: channel_id}) do
    case Enum.find_index(list_channels(), &(&1.id == channel_id)) do
      nil -> nil
      index -> index + 1
    end
  end

  def list_all_channels do
    Channel |> order_by([c], asc: c.name) |> Repo.all()
  end

  def stats do
    %{
      channels: Repo.aggregate(from(c in Channel, where: is_nil(c.archived_at)), :count),
      messages: Repo.aggregate(Message, :count),
      recent_messages:
        Repo.aggregate(from(m in Message, where: m.inserted_at > ago(24, "hour")), :count)
    }
  end

  def get_channel!(id), do: Repo.get!(Channel, id)

  def get_channel_by_slug(slug) when is_binary(slug) do
    Repo.get_by(Channel, slug: Channel.slugify(slug))
  end

  def get_public_channel_by_slug(slug) do
    Channel
    |> where([c], c.slug == ^Channel.slugify(slug) and is_nil(c.archived_at))
    |> Repo.one()
  end

  def create_channel(attrs) do
    case %Channel{} |> Channel.changeset(attrs) |> Repo.insert() do
      {:ok, channel} = result ->
        Phoenix.PubSub.broadcast(SlopDimension.PubSub, "channels", {:channel_created, channel})
        result

      error ->
        error
    end
  end

  def change_channel(channel, attrs \\ %{}), do: Channel.changeset(channel, attrs)

  def update_channel(%Channel{} = channel, attrs) do
    channel |> Channel.changeset(attrs) |> Repo.update()
  end

  def recent_messages(%Channel{id: channel_id}, limit \\ @history_limit) do
    Message
    |> where([m], m.channel_id == ^channel_id)
    |> order_by([m], desc: m.inserted_at, desc: m.id)
    |> limit(^min(limit, @history_limit))
    |> Repo.all()
    |> Enum.reverse()
  end

  def get_message!(id), do: Repo.get!(Message, id)

  def change_message(message \\ %Message{}, attrs \\ %{}), do: Message.changeset(message, attrs)

  def create_message(channel, visitor_id, attrs),
    do: create_message(channel, visitor_id, nil, attrs)

  def create_message(%Channel{archived_at: nil} = channel, visitor_id, ip_hash, attrs)
      when is_binary(visitor_id) do
    changeset =
      %Message{
        channel_id: channel.id,
        visitor_id: visitor_id,
        ip_hash: normalize_ip_hash(ip_hash)
      }
      |> Message.changeset(attrs)

    Ecto.Multi.new()
    |> Ecto.Multi.insert(:message, changeset)
    |> Media.enqueue_for_message(:message)
    |> Repo.transaction()
    |> case do
      {:ok, %{message: message}} -> {:ok, message}
      {:error, _step, reason, _changes} -> {:error, reason}
    end
  end

  def create_message(%Channel{}, _visitor_id, _ip_hash, _attrs), do: {:error, :archived}

  def room_topic(%Channel{id: id}), do: room_topic(id)
  def room_topic(id) when is_integer(id), do: "room:#{id}"
  def visitor_topic(visitor_id) when is_binary(visitor_id), do: "visitor:#{visitor_id}"

  def broadcast_message(message) do
    Phoenix.PubSub.broadcast(
      SlopDimension.PubSub,
      room_topic(message.channel_id),
      {:message_created, message}
    )

    Media.broadcast_playback_snapshot(message.channel_id)

    :ok
  end

  defp normalize_ip_hash(value) when is_binary(value) do
    if value =~ ~r/^[A-Za-z0-9_-]{43}$/, do: value
  end

  defp normalize_ip_hash(_value), do: nil

  defp wrapped_index(_index, 0, _direction), do: nil
  defp wrapped_index(index, length, :next), do: rem(index + 1, length)
  defp wrapped_index(index, length, :previous), do: rem(index - 1 + length, length)

  defp adjacent_to_archived([], _channel, _direction), do: nil

  defp adjacent_to_archived(channels, channel, :next) do
    Enum.find(channels, &(channel_order(&1) > channel_order(channel))) || hd(channels)
  end

  defp adjacent_to_archived(channels, channel, :previous) do
    channels
    |> Enum.reverse()
    |> Enum.find(&(channel_order(&1) < channel_order(channel)))
    |> then(&(&1 || List.last(channels)))
  end

  defp channel_order(channel), do: {String.downcase(channel.name), channel.id}
end
