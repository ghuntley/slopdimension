defmodule SlopDimensionWeb.LiveReactions do
  alias SlopDimension.Media
  alias SlopDimension.Moderation

  @max_pulses 4

  def hydrate(socket, nil, _visitor) do
    socket
    |> Phoenix.Component.assign_new(:reaction_counts, fn -> %{like: 0, dislike: 0} end)
    |> Phoenix.Component.assign_new(:viewer_reaction, fn -> nil end)
  end

  def hydrate(socket, now_playing, visitor) do
    socket
    |> Phoenix.Component.assign(:reaction_counts, now_playing.reactions)
    |> Phoenix.Component.assign(
      :viewer_reaction,
      Media.viewer_reaction(now_playing.media_id, visitor.id)
    )
  end

  def react(socket, channel_id, visitor, params) do
    with {:ok, media_id} <- parse_integer(params["media_id"]),
         kind when kind in ["like", "dislike"] <- params["reaction"],
         {:ok, pulses} <- parse_pulses(params["pulses"]),
         %{media_id: ^media_id} <- socket.assigns.now_playing,
         :ok <- Moderation.allow_action(visitor.id, :reaction),
         nil <- Moderation.active_ban(visitor.id, visitor.ip_hash),
         {:ok, result} <- Media.record_reaction(channel_id, media_id, visitor.id, kind) do
      broadcast_delta(channel_id, media_id, visitor.id, result)
      broadcast_burst(channel_id, media_id, kind, pulses)
      {:reply, %{accepted: true}, socket}
    else
      _reason -> {:reply, %{accepted: false}, socket}
    end
  end

  def apply_delta(socket, media_id, delta, voter_id, reaction) do
    if current_media?(socket, media_id) do
      counts = %{
        like: max(socket.assigns.reaction_counts.like + delta.like, 0),
        dislike: max(socket.assigns.reaction_counts.dislike + delta.dislike, 0)
      }

      socket = Phoenix.Component.assign(socket, :reaction_counts, counts)

      if socket.assigns.visitor.id == voter_id do
        Phoenix.Component.assign(socket, :viewer_reaction, reaction)
      else
        socket
      end
    else
      socket
    end
  end

  def push_burst(socket, media_id, reaction, pulses) do
    if current_media?(socket, media_id) do
      Phoenix.LiveView.push_event(socket, "media_reaction_burst", %{
        media_id: media_id,
        reaction: reaction,
        pulses: pulses
      })
    else
      socket
    end
  end

  defp current_media?(socket, media_id) do
    match?(%{media_id: ^media_id}, socket.assigns.now_playing)
  end

  defp broadcast_delta(_channel_id, _media_id, _visitor_id, %{delta: %{like: 0, dislike: 0}}),
    do: :ok

  defp broadcast_delta(channel_id, media_id, visitor_id, result) do
    Phoenix.PubSub.broadcast(
      SlopDimension.PubSub,
      Media.playback_topic(channel_id),
      {:media_reaction_delta, channel_id, media_id, result.delta, visitor_id, result.reaction}
    )
  end

  defp broadcast_burst(channel_id, media_id, reaction, pulses) do
    Phoenix.PubSub.broadcast(
      SlopDimension.PubSub,
      Media.playback_topic(channel_id),
      {:media_reaction_burst, channel_id, media_id, reaction, pulses}
    )
  end

  defp parse_integer(value) when is_integer(value), do: {:ok, value}

  defp parse_integer(value) when is_binary(value) do
    case Integer.parse(value) do
      {integer, ""} -> {:ok, integer}
      _invalid -> :error
    end
  end

  defp parse_integer(_value), do: :error

  defp parse_pulses(value) do
    with {:ok, pulses} <- parse_integer(value),
         true <- pulses > 0 do
      {:ok, min(pulses, @max_pulses)}
    else
      _invalid -> :error
    end
  end
end
