defmodule SlopDimension.Repo.Migrations.AddHistoricalReplayState do
  use Ecto.Migration

  def up do
    alter table(:message_media) do
      add :replay_generation, :integer, null: false, default: 0
      add :replay_rank, :bigint
      add :last_replayed_at, :utc_datetime
    end

    execute("""
    UPDATE message_media
    SET replay_rank = (random() * 9223372036854775806)::bigint
    WHERE replay_rank IS NULL
    """)

    alter table(:message_media) do
      modify :replay_rank, :bigint, null: false
    end

    alter table(:channel_streams) do
      add :replay_cycle, :integer, null: false, default: 0

      add :last_replayed_message_id,
          references(:messages, on_delete: :nilify_all)
    end

    create index(:message_media, [
             :channel_id,
             :state,
             :replay_generation,
             :replay_rank,
             :message_id
           ])
  end

  def down do
    drop index(:message_media, [
           :channel_id,
           :state,
           :replay_generation,
           :replay_rank,
           :message_id
         ])

    alter table(:channel_streams) do
      remove :last_replayed_message_id
      remove :replay_cycle
    end

    alter table(:message_media) do
      remove :last_replayed_at
      remove :replay_rank
      remove :replay_generation
    end
  end
end
