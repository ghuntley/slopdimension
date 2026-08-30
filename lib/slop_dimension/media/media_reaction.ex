defmodule SlopDimension.Media.MediaReaction do
  use Ecto.Schema
  import Ecto.Changeset

  alias SlopDimension.Media.MessageMedia

  schema "media_reactions" do
    field :visitor_id, :string
    field :kind, :string

    belongs_to :message_media, MessageMedia
    timestamps(type: :utc_datetime)
  end

  def changeset(reaction, attrs) do
    reaction
    |> cast(attrs, [:kind])
    |> validate_required([:visitor_id, :message_media_id, :kind])
    |> validate_inclusion(:kind, ~w(like dislike))
    |> unique_constraint([:message_media_id, :visitor_id])
    |> check_constraint(:kind, name: :media_reactions_kind_check)
  end
end
