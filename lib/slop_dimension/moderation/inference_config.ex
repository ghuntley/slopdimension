defmodule SlopDimension.Moderation.InferenceConfig do
  use Ecto.Schema
  import Ecto.Changeset

  @models ~w(gpt-5.6-luna gpt-5.6-terra gpt-5.6-sol)

  schema "moderation_inference_configs" do
    field :singleton, :boolean, default: true
    field :provider, :string, default: "openai_codex"
    field :model, :string, default: "gpt-5.6-luna"
    field :credential_ciphertext, :binary
    field :credential_nonce, :binary
    field :credential_auth_tag, :binary
    field :credential_key_version, :integer
    field :credential_expires_at, :utc_datetime
    field :last_verified_at, :utc_datetime
    field :last_refreshed_at, :utc_datetime
    field :last_error_code, :string

    timestamps(type: :utc_datetime)
  end

  def models, do: @models

  def changeset(config, attrs) do
    config
    |> cast(attrs, [
      :model,
      :credential_ciphertext,
      :credential_nonce,
      :credential_auth_tag,
      :credential_key_version,
      :credential_expires_at,
      :last_verified_at,
      :last_refreshed_at,
      :last_error_code
    ])
    |> validate_inclusion(:model, @models)
    |> validate_credential_envelope()
  end

  def connected?(%__MODULE__{} = config) do
    Enum.all?(
      [
        config.credential_ciphertext,
        config.credential_nonce,
        config.credential_auth_tag,
        config.credential_key_version
      ],
      &(not is_nil(&1))
    )
  end

  defp validate_credential_envelope(changeset) do
    fields = [
      :credential_ciphertext,
      :credential_nonce,
      :credential_auth_tag,
      :credential_key_version
    ]

    present = Enum.count(fields, &(not is_nil(get_field(changeset, &1))))

    if present in [0, length(fields)] do
      changeset
    else
      add_error(changeset, :credential_ciphertext, "credential envelope must be complete")
    end
  end
end
