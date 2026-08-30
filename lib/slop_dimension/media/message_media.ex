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
    field :encoding_version, :integer, default: 3
    field :storyboard, :map
    field :storyboard_version, :integer
    field :storyboard_model, :string
    field :video_prompt_revision, :integer, default: 0
    field :render_provider, :string
    field :hidden_at, :utc_datetime
    field :replay_generation, :integer, default: 0
    field :replay_rank, :integer
    field :last_replayed_at, :utc_datetime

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
      :encoding_version,
      :storyboard,
      :storyboard_version,
      :storyboard_model,
      :video_prompt_revision,
      :render_provider,
      :hidden_at,
      :replay_generation,
      :replay_rank,
      :last_replayed_at
    ])
    |> validate_required([:message_id, :channel_id, :state])
    |> put_replay_rank()
    |> validate_required([:replay_generation, :replay_rank])
    |> validate_number(:replay_generation, greater_than_or_equal_to: 0)
    |> validate_inclusion(:state, @states)
    |> unique_constraint(:message_id)
  end

  def random_replay_rank do
    <<rank::unsigned-64>> = :crypto.strong_rand_bytes(8)
    rem(rank, 9_223_372_036_854_775_807)
  end

  defp put_replay_rank(changeset) do
    if get_field(changeset, :replay_rank) do
      changeset
    else
      put_change(changeset, :replay_rank, random_replay_rank())
    end
  end
end
