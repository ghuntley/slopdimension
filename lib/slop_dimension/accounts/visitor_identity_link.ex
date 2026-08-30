defmodule SlopDimension.Accounts.VisitorIdentityLink do
  use Ecto.Schema

  schema "visitor_identity_links" do
    field :visitor_id, :string
    belongs_to :user, SlopDimension.Accounts.User
    timestamps(type: :utc_datetime, updated_at: false)
  end
end
