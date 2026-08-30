defmodule SlopDimension.Media.ChannelStream do
  use Ecto.Schema
  import Ecto.Changeset

  alias SlopDimension.Chat.{Channel, Message}

  schema "channel_streams" do
    field :state, :string, default: "idle"
    field :last_error, :string
    field :last_heartbeat_at, :utc_datetime
    belongs_to :channel, Channel
    belongs_to :last_delivered_message, Message
    timestamps(type: :utc_datetime)
  end

  def changeset(stream, attrs) do
    stream
    |> cast(attrs, [
      :channel_id,
      :last_delivered_message_id,
      :state,
      :last_error,
      :last_heartbeat_at
    ])
    |> validate_required([:channel_id, :state])
    |> validate_inclusion(:state, ~w(idle publishing error stopped))
    |> unique_constraint(:channel_id)
  end
end
