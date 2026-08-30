defmodule SlopDimension.Moderation.ContentModerationDecision do
  use Ecto.Schema
  import Ecto.Changeset

  schema "content_moderation_decisions" do
    field :outcome, :string
    field :category, :string
    field :flags, {:array, :string}, default: []
    field :confidence, :integer
    field :policy_version, :string
    field :model, :string
    field :latency_ms, :integer
    field :source, :string
    field :content_fingerprint, :string
    belongs_to :channel, SlopDimension.Chat.Channel
    belongs_to :message, SlopDimension.Chat.Message
    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(decision, attrs) do
    decision
    |> cast(attrs, [
      :outcome,
      :category,
      :flags,
      :confidence,
      :policy_version,
      :model,
      :latency_ms,
      :source,
      :content_fingerprint,
      :channel_id,
      :message_id
    ])
    |> validate_required([
      :outcome,
      :category,
      :flags,
      :confidence,
      :policy_version,
      :model,
      :latency_ms,
      :source,
      :content_fingerprint,
      :channel_id
    ])
    |> validate_inclusion(:outcome, ~w(allowed rejected expired ineligible))
    |> validate_number(:confidence, greater_than_or_equal_to: 0, less_than_or_equal_to: 100)
  end
end
