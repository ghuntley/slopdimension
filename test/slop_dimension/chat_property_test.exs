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

  property "recent history returns only the newest 100 in stable order" do
    check all(total <- integer(101..120), max_runs: 25) do
      {:ok, channel} =
        Chat.create_channel(%{name: "History #{System.unique_integer([:positive])}"})

      messages =
        for number <- 1..total do
          {:ok, message} =
            Chat.create_message(channel, "visitor", %{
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
