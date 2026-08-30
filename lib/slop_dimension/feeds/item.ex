defmodule SlopDimension.Feeds.Item do
  use Ecto.Schema
  import Ecto.Changeset

  schema "feed_items" do
    field :guid_hash, :string
    field :source_url, :string
    field :published_at, :utc_datetime
    field :status, :string, default: "discovered"
    field :headline, :string
    field :description, :string
    field :article_paragraphs, {:array, :string}, default: []
    field :image_url, :string
    field :image_caption, :string
    field :image_relative_path, :string
    field :content_fingerprint, :string
    field :attempts, :integer, default: 0
    field :last_error_code, :string
    field :processed_at, :utc_datetime
    field :payload_ciphertext, :binary
    field :payload_iv, :binary
    field :payload_tag, :binary
    belongs_to :feed_source, SlopDimension.Feeds.Source
    belongs_to :message, SlopDimension.Chat.Message
    timestamps(type: :utc_datetime)
  end

  def changeset(item, attrs) do
    item
    |> cast(attrs, [
      :feed_source_id,
      :message_id,
      :guid_hash,
      :source_url,
      :published_at,
      :status,
      :headline,
      :description,
      :article_paragraphs,
      :image_url,
      :image_caption,
      :image_relative_path,
      :content_fingerprint,
      :attempts,
      :last_error_code,
      :processed_at
    ])
    |> validate_required([:feed_source_id, :guid_hash, :source_url, :status])
    |> validate_inclusion(:status, ~w(discovered processing accepted rejected unusable))
    |> unique_constraint([:feed_source_id, :guid_hash])
  end
end
