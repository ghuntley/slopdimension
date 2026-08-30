defmodule SlopDimension.Repo.Migrations.CreateContentModerationTables do
  use Ecto.Migration

  def change do
    create table(:content_moderation_decisions) do
      add :outcome, :string, null: false
      add :category, :string, null: false
      add :flags, {:array, :string}, null: false, default: []
      add :confidence, :integer, null: false
      add :policy_version, :string, null: false
      add :model, :string, null: false
      add :latency_ms, :integer, null: false
      add :source, :string, null: false
      add :content_fingerprint, :string, null: false
      add :channel_id, references(:channels, on_delete: :restrict), null: false
      add :message_id, references(:messages, on_delete: :nilify_all)

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:content_moderation_decisions, [:inserted_at])
    create index(:content_moderation_decisions, [:outcome, :category])
    create index(:content_moderation_decisions, [:channel_id])
    create index(:content_moderation_decisions, [:message_id])

    create constraint(:content_moderation_decisions, :moderation_decision_outcome,
             check: "outcome IN ('allowed', 'rejected', 'expired', 'ineligible')"
           )

    create constraint(:content_moderation_decisions, :moderation_decision_confidence,
             check: "confidence >= 0 AND confidence <= 100"
           )

    create table(:pending_moderation_submissions) do
      add :channel_id, references(:channels, on_delete: :delete_all), null: false
      add :ciphertext, :binary, null: false
      add :nonce, :binary, null: false
      add :auth_tag, :binary, null: false
      add :key_version, :integer, null: false, default: 1
      add :content_fingerprint, :string, null: false
      add :expires_at, :utc_datetime, null: false

      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:pending_moderation_submissions, [:expires_at])
    create index(:pending_moderation_submissions, [:channel_id])
  end
end
