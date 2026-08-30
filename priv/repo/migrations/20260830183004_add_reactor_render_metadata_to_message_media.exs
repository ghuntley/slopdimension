defmodule SlopDimension.Repo.Migrations.AddReactorRenderMetadataToMessageMedia do
  use Ecto.Migration

  def change do
    alter table(:message_media) do
      add :storyboard, :map
      add :storyboard_version, :integer
      add :storyboard_model, :string
      add :render_provider, :string
    end

    create index(:message_media, [:encoding_version, :state])
  end
end
