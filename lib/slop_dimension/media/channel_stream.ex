defmodule SlopDimension.Media.ChannelStream do
  use Ecto.Schema
  import Ecto.Changeset

  alias SlopDimension.Chat.{Channel, Message}

  schema "channel_streams" do
    field :state, :string, default: "idle"
    field :last_error, :string
    field :last_heartbeat_at, :utc_datetime
    field :replay_cycle, :integer, default: 0
    field :current_playback_kind, :string
    field :current_started_at, :utc_datetime
    field :current_duration_ms, :integer
    belongs_to :channel, Channel
    belongs_to :last_delivered_message, Message
    belongs_to :last_replayed_message, Message
    belongs_to :current_message, Message
    timestamps(type: :utc_datetime)
  end

  def changeset(stream, attrs) do
    stream
    |> cast(attrs, [
      :channel_id,
      :last_delivered_message_id,
      :last_replayed_message_id,
      :current_message_id,
      :current_playback_kind,
      :current_started_at,
      :current_duration_ms,
      :state,
      :last_error,
      :last_heartbeat_at,
      :replay_cycle
    ])
    |> validate_required([:channel_id, :state])
    |> validate_number(:replay_cycle, greater_than_or_equal_to: 0)
    |> validate_number(:current_duration_ms, greater_than: 0)
    |> validate_inclusion(:state, ~w(idle publishing error stopped))
    |> validate_inclusion(:current_playback_kind, ~w(live history idle))
    |> unique_constraint(:channel_id)
  end
end
