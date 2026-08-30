defmodule SlopDimension.Chat.Message do
  use Ecto.Schema
  import Ecto.Changeset

  alias SlopDimension.Accounts.Admin
  alias SlopDimension.Chat.Channel

  schema "messages" do
    field :visitor_id, :string
    field :ip_hash, :string
    field :nickname, :string
    field :body, :string
    field :deleted_at, :utc_datetime
    field :deletion_reason, :string

    belongs_to :channel, Channel
    belongs_to :deleted_by, Admin
    has_one :feed_item, SlopDimension.Feeds.Item

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(message, attrs) do
    message
    |> cast(attrs, [:nickname, :body])
    |> update_change(:nickname, &String.trim/1)
    |> update_change(:body, &String.trim/1)
    |> validate_required([:nickname, :body])
    |> validate_length(:nickname, max: 24)
    |> validate_length(:body, max: 500)
  end
end
