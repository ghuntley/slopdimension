defmodule SlopDimension.Repo.Migrations.AddEncodingVersionToMessageMedia do
  use Ecto.Migration

  def change do
    alter table(:message_media) do
      add :encoding_version, :integer, null: false, default: 1
    end
  end
end
