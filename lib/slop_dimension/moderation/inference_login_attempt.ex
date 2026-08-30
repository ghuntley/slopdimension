defmodule SlopDimension.Moderation.InferenceLoginAttempt do
  use Ecto.Schema
  import Ecto.Changeset

  alias SlopDimension.Accounts.Admin
  alias SlopDimension.Moderation.InferenceConfig

  @statuses ~w(pending testing connected cancelled expired failed)

  schema "moderation_inference_login_attempts" do
    field :model, :string
    field :status, :string
    field :device_auth_id, :string
    field :user_code, :string
    field :verification_url, :string
    field :interval_seconds, :integer
    field :expires_at, :utc_datetime
    field :error_code, :string

    belongs_to :admin, Admin
    timestamps(type: :utc_datetime)
  end

  def changeset(attempt, attrs) do
    attempt
    |> cast(attrs, [
      :model,
      :status,
      :device_auth_id,
      :user_code,
      :verification_url,
      :interval_seconds,
      :expires_at,
      :error_code
    ])
    |> validate_required([:model, :status, :expires_at])
    |> validate_inclusion(:model, InferenceConfig.models())
    |> validate_inclusion(:status, @statuses)
    |> validate_number(:interval_seconds, greater_than_or_equal_to: 1)
  end
end
