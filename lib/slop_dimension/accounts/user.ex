defmodule SlopDimension.Accounts.User do
  use Ecto.Schema
  import Ecto.Changeset

  schema "users" do
    field :email, :string
    field :nickname, :string
    field :visitor_id, :string
    field :confirmed_at, :utc_datetime
    has_many :tokens, SlopDimension.Accounts.UserToken
    has_many :visitor_identity_links, SlopDimension.Accounts.VisitorIdentityLink
    timestamps(type: :utc_datetime)
  end

  def email_changeset(user, attrs) do
    user
    |> cast(attrs, [:email])
    |> update_change(:email, &(&1 |> String.trim() |> String.downcase()))
    |> validate_required([:email])
    |> validate_format(:email, ~r/^[^@,;\s]+@[^@,;\s]+$/)
    |> validate_length(:email, max: 160)
    |> unique_constraint(:email)
  end

  def nickname_changeset(user, attrs) do
    user
    |> cast(attrs, [:nickname])
    |> update_change(:nickname, &String.trim/1)
    |> validate_required([:nickname])
    |> validate_length(:nickname, min: 1, max: 24)
  end
end
