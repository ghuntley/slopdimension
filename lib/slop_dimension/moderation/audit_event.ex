defmodule SlopDimension.Moderation.AuditEvent do
  use Ecto.Schema
  import Ecto.Changeset

  alias SlopDimension.Accounts.Admin

  schema "audit_events" do
    field :action, :string
    field :target_type, :string
    field :target_id, :string
    field :reason, :string
    field :metadata, :map, default: %{}

    belongs_to :admin, Admin
    timestamps(type: :utc_datetime, updated_at: false)
  end

  def changeset(event, attrs) do
    event
    |> cast(attrs, [:action, :target_type, :target_id, :reason, :metadata])
    |> validate_required([:action, :target_type, :target_id, :reason])
    |> validate_length(:reason, max: 500)
  end
end
