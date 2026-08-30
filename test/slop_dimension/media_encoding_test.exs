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
    assert media.duration_ms == 8_000
    assert media.render_provider == "reactor"
    assert media.storyboard_version == SlopDimension.Media.Storyboard.version()
    assert media.storyboard_model == "test:storyboard"
    assert media.video_prompt_revision == channel.video_prompt_revision
    assert {:ok, path} = Media.archive_path(media)
    assert File.regular?(path)
    assert byte_size(media.checksum) == 64
    assert Path.wildcard(path <> ".*.tmp.mp4") == []
    assert Path.wildcard(path <> ".*.txt") == []
    assert keyframe_count(path) >= 4
    duration = clip_duration(path)
    assert duration >= 7.95
    assert duration <= 8.05

    assert audio_stream(path) == %{
             "channels" => 2,
             "codec_name" => "aac",
             "sample_rate" => "48000"
           }
  end

  test "a failed channel-prompt refresh preserves the older playable archive and revision" do
    File.mkdir_p!(SlopDimension.Media.Storage.root())
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Preserved upgrade room"})

    {:ok, message} =
      Chat.create_message(channel, "visitor", %{nickname: "Guest", body: "keep the old clip"})

    assert :ok = perform_job(EncodeWorker, %{message_id: message.id}, attempt: 1)
    original = Media.get_by_message(message.id)

    {:ok, updated_channel} =
      Chat.update_channel(channel, %{video_prompt: "Clockwork papaya newsroom"})

    previous = Application.get_env(:slop_dimension, :media_renderer)
    Application.put_env(:slop_dimension, :media_renderer, SlopDimension.TestFailingMediaRenderer)

    on_exit(fn ->
      Application.put_env(:slop_dimension, :media_renderer, previous)
    end)

    assert {:error, "renderer_failed"} =
             Media.encode_message(message.id, 2,
               video_prompt_revision: updated_channel.video_prompt_revision
             )

    upgraded = Media.get_by_message(message.id)
    assert upgraded.state == "ready"
    assert upgraded.relative_path == original.relative_path
    assert upgraded.checksum == original.checksum
    assert upgraded.video_prompt_revision == original.video_prompt_revision
    assert upgraded.video_prompt_revision < updated_channel.video_prompt_revision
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

  defp audio_stream(path) do
    {output, 0} =
      System.cmd(System.find_executable("ffprobe") || "ffprobe", [
        "-v",
        "error",
        "-select_streams",
        "a:0",
        "-show_entries",
        "stream=codec_name,sample_rate,channels",
        "-of",
        "json",
        path
      ])

    output |> Jason.decode!() |> Map.fetch!("streams") |> List.first()
  end

  defp clip_duration(path) do
    {output, 0} =
      System.cmd(System.find_executable("ffprobe") || "ffprobe", [
        "-v",
        "error",
        "-show_entries",
        "format=duration",
        "-of",
        "default=noprint_wrappers=1:nokey=1",
        path
      ])

    output |> String.trim() |> String.to_float()
  end
end
