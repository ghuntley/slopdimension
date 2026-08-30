defmodule SlopDimension.MediaPropertyTest do
  use SlopDimension.DataCase, async: true
  use ExUnitProperties

  alias SlopDimension.{Chat, Media, Repo}
  alias SlopDimension.Media.{MessageMedia, Storage, Storyboard}

  property "Reactor storyboard schedules and seeds stay deterministic and bounded" do
    check all(message_id <- positive_integer(), kind <- member_of([:chat, :feed])) do
      prompts = Enum.map(Storyboard.schedule(kind), &"Family-safe cinematic prompt #{&1}")
      captions = Enum.map(Storyboard.schedule(kind), &"FERAL FRUIT BEAT #{&1}")

      narration =
        if kind == :chat,
          do: "Bro summoned banana sharks and the chat is completely cooked today",
          else:
            "Breaking: tactical pineapple crocodiles entered the timeline, and this developing headline is now aggressively overcooked for everyone watching."

      assert {:ok, storyboard} =
               Storyboard.validate(
                 %{"prompts" => prompts, "captions" => captions, "narration" => narration},
                 kind,
                 message_id
               )

      assert storyboard["seed"] == Storyboard.seed(message_id)
      assert storyboard["target_chunks"] == 7
      assert Storyboard.duration_ms(kind) == 8_000
      assert Enum.map(storyboard["beats"], & &1["at_chunk"]) == Storyboard.schedule(kind)
      assert Enum.all?(storyboard["beats"], &(String.length(&1["prompt"]) <= 900))
      assert Enum.all?(storyboard["beats"], &(String.length(&1["caption"]) <= 36))
      assert storyboard["narration"] == narration
    end
  end

  property "card duration is deterministic and bounded" do
    check all(body <- string(:printable, max_length: 800)) do
      duration = Media.duration_ms(body)
      assert duration == Media.duration_ms(body)
      assert duration in 4_000..15_000
    end
  end

  property "archive paths remain relative and channel isolated" do
    check all(
            channel_id <- positive_integer(),
            message_id <- positive_integer(),
            body <- string(:printable, max_length: 100)
          ) do
      path = Storage.relative_path(channel_id, message_id, body)
      assert path =~ "channels/#{channel_id}/#{message_id}-"
      refute Path.type(path) == :absolute
      refute String.contains?(path, "..")
    end
  end

  property "completed replay entries cannot remain eligible in the active cycle" do
    check all(
            current_generation <- non_negative_integer(),
            replay_cycle <- non_negative_integer()
          ) do
      advanced = Media.advance_replay_generation(current_generation, replay_cycle)

      assert advanced > replay_cycle
      assert advanced >= current_generation
    end
  end

  property "a persisted shuffle covers the complete eligible channel catalog before repeating" do
    check all(
            ranks <-
              uniq_list_of(integer(1..1_000_000), min_length: 2, max_length: 7),
            max_runs: 25
          ) do
      suffix = System.unique_integer([:positive, :monotonic])
      {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Property replay #{suffix}"})

      {:ok, other_channel} =
        Chat.create_channel(user_scope(), %{name: "Property other #{suffix}"})

      Media.ensure_stream(channel.id)
      Media.ensure_stream(other_channel.id)

      eligible =
        ranks
        |> Enum.with_index(1)
        |> Enum.map(fn {rank, number} ->
          media = ready_and_delivered(channel, "eligible #{number}")

          media
          |> MessageMedia.changeset(%{replay_rank: rank})
          |> Repo.update!()
        end)

      _other_media = ready_and_delivered(other_channel, "other channel")
      hidden = ready_and_delivered(channel, "moderated")

      hidden
      |> MessageMedia.changeset(%{state: "hidden", hidden_at: DateTime.utc_now(:second)})
      |> Repo.update!()

      {:ok, undelivered_message} =
        Chat.create_message(channel, "undelivered-#{channel.id}", %{
          nickname: "Guest",
          body: "not delivered"
        })

      _undelivered = ready_media(undelivered_message, 0)

      played =
        for _ <- eligible do
          {candidate, cycle} = Media.next_for_replay(channel.id)
          assert candidate.channel_id == channel.id
          assert candidate.state == "ready"
          assert candidate.id in Enum.map(eligible, & &1.id)
          assert {:ok, _stream} = Media.mark_replayed(channel.id, candidate.id, cycle)
          candidate
        end

      assert Enum.map(played, & &1.id) ==
               eligible
               |> Enum.sort_by(& &1.replay_rank)
               |> Enum.map(& &1.id)

      assert MapSet.size(MapSet.new(Enum.map(played, & &1.id))) == length(eligible)

      {next_cycle, _cycle} = Media.next_for_replay(channel.id)
      refute next_cycle.id == List.last(played).id
    end
  end

  property "rendered card lines remain within the configured width" do
    check all(text <- string(:printable, max_length: 600)) do
      wrapped = Media.wrap_text(text, 42)
      assert Enum.all?(String.split(wrapped, "\n"), &(String.length(&1) <= 42))
      assert Media.wrap_text(text, 42) == wrapped
    end
  end

  property "delivery cursor reduction is monotonic and duplicate-resistant" do
    check all(ids <- list_of(non_negative_integer(), max_length: 200)) do
      reduced = Enum.reduce(ids, nil, &Media.advance_cursor(&2, {0, &1}))
      expected = if ids == [], do: nil, else: {0, Enum.max(ids)}
      assert reduced == expected
      assert Enum.reduce(ids ++ ids, nil, &Media.advance_cursor(&2, {0, &1})) == expected
    end
  end

  property "moderation hiding is monotonic across generated media outcomes" do
    check all(events <- list_of(member_of([:encoded, {:failed, true}, {:failed, false}]))) do
      assert Enum.reduce(events, "hidden", &Media.archive_state(&2, &1)) == "hidden"
    end
  end

  test "absolute paths cannot escape the configured archive" do
    assert {:error, :unsafe_path} = Storage.absolute_path("../../etc/passwd")
  end

  test "archive paths cannot traverse a symlink inside the archive root" do
    root = Storage.root()
    unique = System.unique_integer([:positive])
    channel_dir = Path.join([root, "channels", to_string(unique)])
    File.mkdir_p!(Path.dirname(channel_dir))
    File.ln_s!(System.tmp_dir!(), channel_dir)

    on_exit(fn -> File.rm(channel_dir) end)

    assert {:error, :unsafe_path} =
             Storage.absolute_path("channels/#{unique}/1-deadbeef.mp4")
  end

  defp ready_and_delivered(channel, body) do
    {:ok, message} =
      Chat.create_message(
        channel,
        "property-visitor-#{System.unique_integer([:positive, :monotonic])}",
        %{nickname: "Guest", body: body}
      )

    media = ready_media(message, MessageMedia.random_replay_rank())
    assert {:ok, _stream} = Media.mark_delivered(channel.id, message.id)
    media
  end

  defp ready_media(message, replay_rank) do
    message.id
    |> Media.get_by_message()
    |> MessageMedia.changeset(%{
      state: "ready",
      relative_path: "channels/#{message.channel_id}/#{message.id}-property.mp4",
      replay_rank: replay_rank
    })
    |> Repo.update!()
  end
end
