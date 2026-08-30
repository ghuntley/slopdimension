defmodule SlopDimension.Feeds.Source do
  use Ecto.Schema
  import Ecto.Changeset

  schema "feed_sources" do
    field :key, :string
    field :name, :string
    field :feed_url, :string
    field :etag, :string
    field :last_modified, :string
    field :last_polled_at, :utc_datetime
    field :last_success_at, :utc_datetime
    field :last_error_code, :string
    belongs_to :channel, SlopDimension.Chat.Channel
    has_many :items, SlopDimension.Feeds.Item, foreign_key: :feed_source_id
    timestamps(type: :utc_datetime)
  end

  def changeset(source, attrs) do
    source
    |> cast(attrs, [
      :key,
      :name,
      :feed_url,
      :channel_id,
      :etag,
      :last_modified,
      :last_polled_at,
      :last_success_at,
      :last_error_code
    ])
    |> validate_required([:key, :name, :feed_url, :channel_id])
    |> unique_constraint(:key)
    |> unique_constraint(:channel_id)
  end
end
