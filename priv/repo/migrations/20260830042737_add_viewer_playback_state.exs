defmodule SlopDimension.Repo.Migrations.AddViewerPlaybackState do
  use Ecto.Migration

  def change do
    alter table(:channel_streams) do
      add :current_message_id, references(:messages, on_delete: :nilify_all)
      add :current_playback_kind, :string
      add :current_started_at, :utc_datetime
      add :current_duration_ms, :integer
    end

    create index(:channel_streams, [:current_message_id])
  end
end
