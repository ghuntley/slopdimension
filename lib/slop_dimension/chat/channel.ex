defmodule SlopDimension.Chat.Channel do
  use Ecto.Schema
  import Ecto.Changeset

  alias SlopDimension.Accounts.Admin
  alias SlopDimension.Chat.Message

  schema "channels" do
    field :name, :string
    field :slug, :string
    field :topic, :string
    field :archived_at, :utc_datetime
    field :system_key, :string
    field :posting_mode, :string, default: "chat"
    field :video_prompt, :string
    field :video_prompt_revision, :integer, default: 1

    belongs_to :archived_by, Admin
    belongs_to :created_by_user, SlopDimension.Accounts.User
    has_many :messages, Message

    timestamps(type: :utc_datetime)
  end

  def system_changeset(channel, attrs) do
    channel
    |> cast(attrs, [:name, :slug, :topic, :system_key, :posting_mode, :video_prompt])
    |> validate_video_prompt_input(attrs)
    |> put_default_video_prompt(attrs)
    |> normalize_video_prompt()
    |> bump_video_prompt_revision()
    |> validate_required([:name, :slug, :system_key, :posting_mode, :video_prompt])
    |> validate_length(:video_prompt, max: 2_000)
    |> validate_inclusion(:posting_mode, ["chat", "feed_only"])
    |> unique_constraint(:slug)
    |> unique_constraint(:system_key)
  end

  def changeset(channel, attrs) do
    channel
    |> cast(attrs, [:name, :slug, :topic, :video_prompt])
    |> update_change(:name, &String.trim/1)
    |> update_change(:topic, &String.trim/1)
    |> put_slug()
    |> validate_video_prompt_input(attrs)
    |> put_default_video_prompt(attrs)
    |> normalize_video_prompt()
    |> bump_video_prompt_revision()
    |> validate_required([:name, :slug, :video_prompt])
    |> validate_length(:name, max: 50)
    |> validate_length(:topic, max: 160)
    |> validate_length(:video_prompt, max: 2_000)
    |> validate_format(:slug, ~r/^[a-z0-9]+(?:-[a-z0-9]+)*$/)
    |> unique_constraint(:slug)
  end

  def slugify(value) when is_binary(value) do
    value
    |> String.normalize(:nfd)
    |> String.replace(~r/[^\x00-\x7F]/u, "")
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/u, "-")
    |> String.trim("-")
  end

  def slugify(_), do: ""

  def default_video_prompt(name, slug, topic) do
    topic =
      if is_binary(topic) and String.trim(topic) != "",
        do: String.trim(topic),
        else: "open channel conversation"

    "Channel identity: \"#{String.trim(name || "Channel")}\" (#{slug || "channel"}). " <>
      "Build a distinct recurring visual world around this topic: \"#{topic}\". " <>
      "Give it its own palette, cast, props, and camera language while varying every clip."
  end

  defp put_slug(changeset) do
    source = get_field(changeset, :slug) || get_field(changeset, :name) || ""
    put_change(changeset, :slug, slugify(source))
  end

  defp put_default_video_prompt(changeset, attrs) do
    if not video_prompt_supplied?(attrs) and is_nil(get_field(changeset, :video_prompt)) do
      put_change(
        changeset,
        :video_prompt,
        default_video_prompt(
          get_field(changeset, :name),
          get_field(changeset, :slug),
          get_field(changeset, :topic)
        )
      )
    else
      changeset
    end
  end

  defp validate_video_prompt_input(changeset, attrs) do
    case Map.get(attrs, :video_prompt, Map.get(attrs, "video_prompt")) do
      prompt when is_binary(prompt) ->
        if String.trim(prompt) == "",
          do: add_error(changeset, :video_prompt, "can't be blank"),
          else: changeset

      _other ->
        changeset
    end
  end

  defp video_prompt_supplied?(attrs),
    do: Map.has_key?(attrs, :video_prompt) or Map.has_key?(attrs, "video_prompt")

  defp normalize_video_prompt(changeset),
    do:
      update_change(changeset, :video_prompt, fn
        prompt when is_binary(prompt) -> String.trim(prompt)
        prompt -> prompt
      end)

  defp bump_video_prompt_revision(%Ecto.Changeset{data: %{id: nil}} = changeset), do: changeset

  defp bump_video_prompt_revision(changeset) do
    case fetch_change(changeset, :video_prompt) do
      {:ok, prompt} when prompt != changeset.data.video_prompt ->
        put_change(changeset, :video_prompt_revision, changeset.data.video_prompt_revision + 1)

      _other ->
        changeset
    end
  end
end
