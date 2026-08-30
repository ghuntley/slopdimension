defmodule SlopDimension.Moderation.PendingSubmission do
  use Ecto.Schema
  import Ecto.Changeset

  schema "pending_moderation_submissions" do
    field :ciphertext, :binary
    field :nonce, :binary
    field :auth_tag, :binary
    field :key_version, :integer, default: 1
    field :content_fingerprint, :string
    field :expires_at, :utc_datetime
    belongs_to :channel, SlopDimension.Chat.Channel
    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(submission, attrs) do
    submission
    |> cast(attrs, [
      :channel_id,
      :ciphertext,
      :nonce,
      :auth_tag,
      :key_version,
      :content_fingerprint,
      :expires_at
    ])
    |> validate_required([
      :channel_id,
      :ciphertext,
      :nonce,
      :auth_tag,
      :key_version,
      :content_fingerprint,
      :expires_at
    ])
  end
end
