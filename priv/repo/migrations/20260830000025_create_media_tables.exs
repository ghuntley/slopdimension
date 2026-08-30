defmodule SlopDimension.Repo.Migrations.CreateMediaTables do
  use Ecto.Migration

  def up do
    Oban.Migration.up(version: 12)

    create table(:message_media) do
      add :message_id, references(:messages, on_delete: :delete_all), null: false
      add :channel_id, references(:channels, on_delete: :delete_all), null: false
      add :state, :string, null: false, default: "pending"
      add :relative_path, :string
      add :checksum, :string
      add :duration_ms, :integer
      add :codec, :string
      add :width, :integer
      add :height, :integer
      add :attempts, :integer, null: false, default: 0
      add :last_error, :text
      add :encoded_at, :utc_datetime
      add :hidden_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:message_media, [:message_id])
    create index(:message_media, [:channel_id, :state, :message_id])

    create table(:channel_streams) do
      add :channel_id, references(:channels, on_delete: :delete_all), null: false
      add :last_delivered_message_id, references(:messages, on_delete: :nilify_all)
      add :state, :string, null: false, default: "idle"
      add :last_error, :text
      add :last_heartbeat_at, :utc_datetime

      timestamps(type: :utc_datetime)
    end

    create unique_index(:channel_streams, [:channel_id])
  end

  def down do
    drop table(:channel_streams)
    drop table(:message_media)
    Oban.Migration.down()
  end
end
