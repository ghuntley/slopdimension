defmodule SlopDimension.Media.MessageMedia do
  use Ecto.Schema
  import Ecto.Changeset

  alias SlopDimension.Chat.{Channel, Message}

  @states ~w(pending encoding ready failed hidden)

  schema "message_media" do
    field :state, :string, default: "pending"
    field :relative_path, :string
    field :checksum, :string
    field :duration_ms, :integer
    field :codec, :string
    field :width, :integer
    field :height, :integer
    field :attempts, :integer, default: 0
    field :last_error, :string
    field :encoded_at, :utc_datetime
    field :hidden_at, :utc_datetime

    belongs_to :message, Message
    belongs_to :channel, Channel
    timestamps(type: :utc_datetime)
  end

  def changeset(media, attrs) do
    media
    |> cast(attrs, [
      :message_id,
      :channel_id,
      :state,
      :relative_path,
      :checksum,
      :duration_ms,
      :codec,
      :width,
      :height,
      :attempts,
      :last_error,
      :encoded_at,
      :hidden_at
    ])
    |> validate_required([:message_id, :channel_id, :state])
    |> validate_inclusion(:state, @states)
    |> unique_constraint(:message_id)
  end
end
