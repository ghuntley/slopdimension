defmodule SlopDimension.Accounts.UserToken do
  use Ecto.Schema

  schema "users_tokens" do
    field :token, :binary
    field :context, :string
    field :sent_to, :string
    belongs_to :user, SlopDimension.Accounts.User
    timestamps(type: :utc_datetime, updated_at: false)
  end

  def digest(token), do: :crypto.hash(:sha256, token)
end
