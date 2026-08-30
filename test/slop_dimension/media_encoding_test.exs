defmodule SlopDimension.MediaEncodingTest do
  use SlopDimension.DataCase, async: false
  use Oban.Testing, repo: SlopDimension.Repo

  alias SlopDimension.{Chat, Media}
  alias SlopDimension.Media.EncodeWorker

  @tag :media_integration
  test "FFmpeg produces and validates the permanent message clip" do
    File.mkdir_p!(SlopDimension.Media.Storage.root())
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Encoded room"})

    {:ok, message} =
      Chat.create_message(channel, "visitor", %{
        nickname: "Guest: 100%",
        body: "A generated message video"
      })

    assert :ok = perform_job(EncodeWorker, %{message_id: message.id}, attempt: 1)

    media = Media.get_by_message(message.id)
    assert media.state == "ready"
    assert media.codec == "h264"
    assert media.width == 1280
    assert media.height == 720
    assert media.duration_ms in 4_000..15_000
    assert {:ok, path} = Media.archive_path(media)
    assert File.regular?(path)
    assert byte_size(media.checksum) == 64
    assert Path.wildcard(path <> ".*.tmp.mp4") == []
    assert Path.wildcard(path <> ".*.txt") == []
    assert keyframe_count(path) >= 4
  end

  @tag :media_integration
  test "a moderated message remains hidden when encoding finishes" do
    File.mkdir_p!(SlopDimension.Media.Storage.root())
    admin = SlopDimensionWeb.ConnCase.admin_fixture()
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Hidden encoding"})

    {:ok, message} =
      Chat.create_message(channel, "visitor", %{nickname: "Guest", body: "private evidence"})

    assert {:ok, _deleted} =
             SlopDimension.Moderation.delete_message(admin, message, "Moderated before encoding")

    assert :ok = perform_job(EncodeWorker, %{message_id: message.id}, attempt: 1)
    media = Media.get_by_message(message.id)
    assert media.state == "hidden"
    assert media.relative_path
    assert {:ok, path} = Media.archive_path(media)
    assert File.regular?(path)
  end

  defp keyframe_count(path) do
    {output, 0} =
      System.cmd(System.find_executable("ffprobe") || "ffprobe", [
        "-v",
        "error",
        "-select_streams",
        "v:0",
        "-show_entries",
        "frame=key_frame",
        "-of",
        "csv=p=0",
        path
      ])

    output
    |> String.split("\n", trim: true)
    |> Enum.count(&(&1 == "1"))
  end
end
