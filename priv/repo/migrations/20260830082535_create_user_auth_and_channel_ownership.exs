defmodule SlopDimension.Repo.Migrations.CreateUserAuthAndChannelOwnership do
  use Ecto.Migration

  def change do
    create table(:users) do
      add :email, :citext, null: false
      add :nickname, :string
      add :visitor_id, :string
      add :confirmed_at, :utc_datetime
      timestamps(type: :utc_datetime)
    end

    create unique_index(:users, [:email])
    create unique_index(:users, [:visitor_id], where: "visitor_id IS NOT NULL")

    create table(:users_tokens) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :token, :binary, null: false
      add :context, :string, null: false
      add :sent_to, :citext
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create index(:users_tokens, [:user_id])
    create unique_index(:users_tokens, [:context, :token])

    create table(:visitor_identity_links) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :visitor_id, :string, null: false
      timestamps(type: :utc_datetime, updated_at: false)
    end

    create unique_index(:visitor_identity_links, [:visitor_id])
    create index(:visitor_identity_links, [:user_id])

    alter table(:admins) do
      add :user_id, references(:users, on_delete: :restrict)
    end

    create unique_index(:admins, [:user_id], where: "user_id IS NOT NULL")

    alter table(:channels) do
      add :created_by_user_id, references(:users, on_delete: :restrict)
    end

    create index(:channels, [:created_by_user_id])
  end
end
