defmodule SlopDimension.Accounts.AdminToken do
  use Ecto.Schema
  import Ecto.Query

  alias SlopDimension.Accounts.AdminToken

  @rand_size 32
  @session_validity_in_days 14

  schema "admins_tokens" do
    field :token, :binary
    field :context, :string
    field :authenticated_at, :utc_datetime
    belongs_to :admin, SlopDimension.Accounts.Admin

    timestamps(type: :utc_datetime, updated_at: false)
  end

  def build_session_token(admin) do
    token = :crypto.strong_rand_bytes(@rand_size)
    authenticated_at = admin.authenticated_at || DateTime.utc_now(:second)

    {token,
     %AdminToken{
       token: token,
       context: "session",
       admin_id: admin.id,
       authenticated_at: authenticated_at
     }}
  end

  def verify_session_token_query(token) do
    query =
      from token in AdminToken,
        join: admin in assoc(token, :admin),
        where: token.token == ^token and token.context == "session",
        where: token.inserted_at > ago(@session_validity_in_days, "day"),
        select: {%{admin | authenticated_at: token.authenticated_at}, token.inserted_at}

    {:ok, query}
  end
end
