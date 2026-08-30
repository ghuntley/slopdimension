defmodule SlopDimension.Chat.Channel do
  use Ecto.Schema
  import Ecto.Changeset

  alias SlopDimension.Accounts.Admin
  alias SlopDimension.Chat.Message

  schema "channels" do
    field :name, :string
    field :slug, :string
    field :topic, :string
    field :archived_at, :utc_datetime
    field :system_key, :string
    field :posting_mode, :string, default: "chat"

    belongs_to :archived_by, Admin
    belongs_to :created_by_user, SlopDimension.Accounts.User
    has_many :messages, Message

    timestamps(type: :utc_datetime)
  end

  def system_changeset(channel, attrs) do
    channel
    |> cast(attrs, [:name, :slug, :topic, :system_key, :posting_mode])
    |> validate_required([:name, :slug, :system_key, :posting_mode])
    |> validate_inclusion(:posting_mode, ["chat", "feed_only"])
    |> unique_constraint(:slug)
    |> unique_constraint(:system_key)
  end

  def changeset(channel, attrs) do
    channel
    |> cast(attrs, [:name, :slug, :topic])
    |> update_change(:name, &String.trim/1)
    |> update_change(:topic, &String.trim/1)
    |> put_slug()
    |> validate_required([:name, :slug])
    |> validate_length(:name, max: 50)
    |> validate_length(:topic, max: 160)
    |> validate_format(:slug, ~r/^[a-z0-9]+(?:-[a-z0-9]+)*$/)
    |> unique_constraint(:slug)
  end

  def slugify(value) when is_binary(value) do
    value
    |> String.normalize(:nfd)
    |> String.replace(~r/[^\x00-\x7F]/u, "")
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/u, "-")
    |> String.trim("-")
  end

  def slugify(_), do: ""

  defp put_slug(changeset) do
    source = get_field(changeset, :slug) || get_field(changeset, :name) || ""
    put_change(changeset, :slug, slugify(source))
  end
end
