defmodule SlopDimension.Moderation.Ban do
  use Ecto.Schema
  import Ecto.Changeset

  alias SlopDimension.Accounts.Admin

  schema "bans" do
    field :visitor_id, :string
    field :ip_hash, :string
    field :reason, :string
    field :expires_at, :utc_datetime
    field :revoked_at, :utc_datetime

    belongs_to :created_by, Admin
    belongs_to :revoked_by, Admin

    timestamps(type: :utc_datetime)
  end

  def changeset(ban, attrs) do
    ban
    |> cast(attrs, [:visitor_id, :ip_hash, :reason, :expires_at])
    |> update_change(:reason, &String.trim/1)
    |> validate_required([:visitor_id, :reason])
    |> validate_length(:reason, max: 500)
    |> validate_format(:ip_hash, ~r/^[A-Za-z0-9_-]{43}$/)
  end

  def active?(%__MODULE__{revoked_at: nil, expires_at: nil}, _now), do: true

  def active?(%__MODULE__{revoked_at: nil, expires_at: expires_at}, now) do
    DateTime.after?(expires_at, now)
  end

  def active?(_ban, _now), do: false
end
