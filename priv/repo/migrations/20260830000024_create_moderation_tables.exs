defmodule SlopDimension.Repo.Migrations.CreateModerationTables do
  use Ecto.Migration

  def change do
    create table(:bans) do
      add :visitor_id, :string, null: false
      add :ip_hash, :string
      add :reason, :string, null: false
      add :expires_at, :utc_datetime
      add :created_by_id, references(:admins, on_delete: :restrict), null: false
      add :revoked_at, :utc_datetime
      add :revoked_by_id, references(:admins, on_delete: :nilify_all)

      timestamps(type: :utc_datetime)
    end

    create index(:bans, [:visitor_id, :expires_at])
    create index(:bans, [:ip_hash, :expires_at])

    create table(:audit_events) do
      add :admin_id, references(:admins, on_delete: :restrict), null: false
      add :action, :string, null: false
      add :target_type, :string, null: false
      add :target_id, :string, null: false
      add :reason, :string
      add :metadata, :map, null: false, default: %{}

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:audit_events, [:inserted_at])
    create index(:audit_events, [:target_type, :target_id])
  end
end
