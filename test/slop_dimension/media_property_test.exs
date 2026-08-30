defmodule SlopDimension.MediaPropertyTest do
  use SlopDimension.DataCase, async: true
  use ExUnitProperties

  alias SlopDimension.Media
  alias SlopDimension.Media.Storage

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

  property "replay boundary retains at most the newest one hundred messages" do
    check all(ids <- list_of(integer(1..10_000), max_length: 250) |> map(&Enum.uniq/1)) do
      descending = Enum.sort(ids, :desc)
      boundary = Media.replay_boundary(descending)
      replayed = if boundary, do: Enum.take_while(descending, &(&1 > boundary)), else: descending

      assert length(replayed) <= 100
      assert replayed == Enum.take(descending, 100)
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
end
