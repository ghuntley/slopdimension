defmodule SlopDimension.Repo.Migrations.CreateChatTables do
  use Ecto.Migration

  def change do
    create table(:channels) do
      add :name, :string, null: false
      add :slug, :string, null: false
      add :topic, :string
      add :archived_at, :utc_datetime
      add :archived_by_id, references(:admins, on_delete: :nilify_all)

      timestamps(type: :utc_datetime)
    end

    create unique_index(:channels, [:slug])
    create index(:channels, [:archived_at])

    create table(:messages) do
      add :channel_id, references(:channels, on_delete: :delete_all), null: false
      add :visitor_id, :string, null: false
      add :ip_hash, :string
      add :nickname, :string, null: false
      add :body, :text, null: false
      add :deleted_at, :utc_datetime
      add :deleted_by_id, references(:admins, on_delete: :nilify_all)
      add :deletion_reason, :string

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:messages, [:channel_id, :inserted_at, :id])
    create index(:messages, [:visitor_id])
  end
end
