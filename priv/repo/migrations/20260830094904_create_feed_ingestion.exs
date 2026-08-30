defmodule SlopDimension.Repo.Migrations.CreateFeedIngestion do
  use Ecto.Migration

  def change do
    alter table(:channels) do
      add :system_key, :string
      add :posting_mode, :string, null: false, default: "chat"
    end

    create unique_index(:channels, [:system_key], where: "system_key IS NOT NULL")

    create table(:feed_sources) do
      add :key, :string, null: false
      add :name, :string, null: false
      add :feed_url, :string, null: false
      add :etag, :string
      add :last_modified, :string
      add :last_polled_at, :utc_datetime
      add :last_success_at, :utc_datetime
      add :last_error_code, :string
      add :channel_id, references(:channels, on_delete: :restrict), null: false
      timestamps(type: :utc_datetime)
    end

    create unique_index(:feed_sources, [:key])
    create unique_index(:feed_sources, [:channel_id])

    create table(:feed_items) do
      add :feed_source_id, references(:feed_sources, on_delete: :delete_all), null: false
      add :message_id, references(:messages, on_delete: :nilify_all)
      add :guid_hash, :string, null: false
      add :source_url, :string, null: false
      add :published_at, :utc_datetime
      add :status, :string, null: false, default: "discovered"
      add :headline, :text
      add :description, :text
      add :article_paragraphs, {:array, :text}, null: false, default: []
      add :image_url, :text
      add :image_caption, :text
      add :image_relative_path, :text
      add :content_fingerprint, :string
      add :attempts, :integer, null: false, default: 0
      add :last_error_code, :string
      add :processed_at, :utc_datetime
      add :payload_ciphertext, :binary
      add :payload_iv, :binary
      add :payload_tag, :binary
      timestamps(type: :utc_datetime)
    end

    create unique_index(:feed_items, [:feed_source_id, :guid_hash])
    create unique_index(:feed_items, [:message_id], where: "message_id IS NOT NULL")
    create index(:feed_items, [:status, :inserted_at])
  end
end
