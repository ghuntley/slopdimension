defmodule SlopDimension.Repo.Migrations.CreateMediaReactions do
  use Ecto.Migration

  def change do
    create table(:media_reactions) do
      add :message_media_id, references(:message_media, on_delete: :delete_all), null: false
      add :visitor_id, :string, null: false
      add :kind, :string, null: false

      timestamps(type: :utc_datetime)
    end

    create unique_index(:media_reactions, [:message_media_id, :visitor_id])
    create index(:media_reactions, [:message_media_id, :kind])

    create constraint(:media_reactions, :media_reactions_kind_check,
             check: "kind IN ('like', 'dislike')"
           )
  end
end
