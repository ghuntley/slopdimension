defmodule SlopDimension.ChatPropertyTest do
  use SlopDimension.DataCase, async: true
  use ExUnitProperties

  alias SlopDimension.Chat
  alias SlopDimension.Chat.Channel

  property "slug normalization is valid and idempotent" do
    check all(value <- string(:alphanumeric, min_length: 1, max_length: 80)) do
      slug = Channel.slugify(value)
      assert slug == Channel.slugify(slug)
      assert slug =~ ~r/^[a-z0-9]+(?:-[a-z0-9]+)*$/
    end
  end

  property "accepted channel and message content respects limits" do
    check all(
            name <- string(:alphanumeric, min_length: 1, max_length: 50),
            nickname <- string(:alphanumeric, min_length: 1, max_length: 24),
            body <- string(:alphanumeric, min_length: 1, max_length: 500)
          ) do
      assert Chat.change_channel(%Channel{}, %{name: name}).valid?

      assert Chat.change_message(%SlopDimension.Chat.Message{}, %{nickname: nickname, body: body}).valid?
    end
  end

  property "derived video prompts are bounded and channel-specific" do
    check all(
            name <- string(:alphanumeric, min_length: 1, max_length: 50),
            topic <- string(:alphanumeric, max_length: 160)
          ) do
      slug = Channel.slugify(name)
      prompt = Channel.default_video_prompt(name, slug, topic)

      assert String.length(prompt) <= 2_000
      assert prompt =~ slug
      assert prompt == Channel.default_video_prompt(name, slug, topic)
    end
  end

  test "video prompt revisions change only when normalized creative direction changes" do
    {:ok, channel} =
      Chat.create_channel(user_scope(), %{name: "Prompt revision", video_prompt: "Neon otters"})

    unchanged = Channel.changeset(channel, %{video_prompt: "  Neon otters  "})
    assert get_field(unchanged, :video_prompt_revision) == 1

    changed = Channel.changeset(channel, %{video_prompt: "Clockwork mango wolves"})
    assert get_field(changed, :video_prompt_revision) == 2

    refute Channel.changeset(channel, %{video_prompt: String.duplicate("x", 2_001)}).valid?
    refute Channel.changeset(channel, %{video_prompt: "   "}).valid?
  end

  test "public television order wraps and excludes archived channels" do
    {:ok, alpha} = Chat.create_channel(user_scope(), %{name: "Alpha tuner"})
    {:ok, beta} = Chat.create_channel(user_scope(), %{name: "Beta tuner"})
    {:ok, _gamma} = Chat.create_channel(user_scope(), %{name: "Gamma tuner"})

    channels = Chat.list_channels()
    alpha_index = Enum.find_index(channels, &(&1.id == alpha.id))
    next = Enum.at(channels, rem(alpha_index + 1, length(channels)))
    previous = Enum.at(channels, rem(alpha_index - 1 + length(channels), length(channels)))

    assert Chat.next_public_channel(alpha, :next).id == next.id
    assert Chat.next_public_channel(alpha, :previous).id == previous.id
    assert Chat.next_public_channel(previous, :next).id == alpha.id
    assert Chat.public_channel_number(beta) == Enum.find_index(channels, &(&1.id == beta.id)) + 1

    beta
    |> Ecto.Changeset.change(archived_at: DateTime.utc_now(:second))
    |> SlopDimension.Repo.update!()

    public_channels = Chat.list_channels()
    next_after_alpha = Chat.next_public_channel(alpha, :next)

    assert next_after_alpha.id ==
             Enum.at(public_channels, rem(alpha_index + 1, length(public_channels))).id

    refute next_after_alpha.id == beta.id
    refute Chat.next_public_channel(beta, :next).id == beta.id
    assert is_nil(Chat.public_channel_number(beta))
  end

  property "recent history returns only the newest 100 in stable order" do
    check all(total <- integer(101..120), max_runs: 25) do
      {:ok, channel} =
        Chat.create_channel(user_scope(), %{name: "History #{System.unique_integer([:positive])}"})

      messages =
        for number <- 1..total do
          {:ok, message} =
            Chat.create_message(channel, "visitor-#{channel.id}-#{number}", %{
              nickname: "Tester",
              body: "message #{number}"
            })

          message
        end

      recent = Chat.recent_messages(channel)
      assert length(recent) == 100
      assert Enum.map(recent, & &1.id) == messages |> Enum.drop(total - 100) |> Enum.map(& &1.id)
    end
  end
end
