defmodule SlopDimension.Repo.Migrations.CreateModerationInferenceConfiguration do
  use Ecto.Migration

  def change do
    create table(:moderation_inference_configs) do
      add :singleton, :boolean, null: false, default: true
      add :provider, :string, null: false, default: "openai_codex"
      add :model, :string, null: false
      add :credential_ciphertext, :binary
      add :credential_nonce, :binary
      add :credential_auth_tag, :binary
      add :credential_key_version, :integer
      add :credential_expires_at, :utc_datetime
      add :last_verified_at, :utc_datetime
      add :last_refreshed_at, :utc_datetime
      add :last_error_code, :string

      timestamps(type: :utc_datetime)
    end

    create unique_index(:moderation_inference_configs, [:singleton])

    create constraint(:moderation_inference_configs, :inference_config_singleton,
             check: "singleton = true"
           )

    create constraint(:moderation_inference_configs, :inference_config_provider,
             check: "provider = 'openai_codex'"
           )

    create table(:moderation_inference_login_attempts) do
      add :admin_id, references(:admins, on_delete: :restrict), null: false
      add :model, :string, null: false
      add :status, :string, null: false
      add :device_auth_id, :string
      add :user_code, :string
      add :verification_url, :string
      add :interval_seconds, :integer
      add :expires_at, :utc_datetime, null: false
      add :error_code, :string

      timestamps(type: :utc_datetime)
    end

    create index(:moderation_inference_login_attempts, [:admin_id])
    create index(:moderation_inference_login_attempts, [:expires_at])

    execute(
      "CREATE UNIQUE INDEX one_active_moderation_inference_login " <>
        "ON moderation_inference_login_attempts ((true)) " <>
        "WHERE status IN ('pending', 'testing')",
      "DROP INDEX one_active_moderation_inference_login"
    )

    create constraint(:moderation_inference_login_attempts, :inference_login_status,
             check:
               "status IN ('pending', 'testing', 'connected', 'cancelled', 'expired', 'failed')"
           )

    create constraint(:moderation_inference_login_attempts, :inference_login_interval,
             check: "interval_seconds IS NULL OR interval_seconds >= 1"
           )
  end
end
