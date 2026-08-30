defmodule SlopDimension.MediaSystemTest do
  use SlopDimension.DataCase, async: false

  @moduletag :media_system

  test "one publisher keeps the same MediaMTX source across clip boundaries" do
    File.mkdir_p!(SlopDimension.Media.Storage.root())
    SlopDimension.Media.ensure_system_cards()

    mediamtx =
      if wait_for_tcp(8554, 1) do
        nil
      else
        open_port("mediamtx", ["mediamtx.yml"])
      end

    on_exit(fn -> close_port(mediamtx) end)
    assert wait_for_tcp(8554)
    assert {:ok, %{status: 200, body: metrics}} = Req.get("http://127.0.0.1:9998/metrics")
    assert metrics =~ "# Paths"
    assert {:ok, %{status: 200}} = Req.get("http://127.0.0.1:9997/v3/paths/list")

    {:ok, channel} =
      SlopDimension.Chat.create_channel(user_scope(), %{
        name: "System #{System.unique_integer([:positive])}"
      })

    slug = channel.slug
    rtsp_url = "rtsp://encoder:development-only-change-me@127.0.0.1:8554/channels/#{slug}"

    {:ok, publisher} =
      SlopDimension.Media.FFmpegPublisher.start_channel(self(), rtsp_url)

    on_exit(fn -> SlopDimension.Media.FFmpegPublisher.stop(publisher) end)

    first_ref = make_ref()

    assert :ok =
             SlopDimension.Media.FFmpegPublisher.play(
               publisher,
               first_ref,
               SlopDimension.Media.system_card_path(:idle),
               5_000
             )

    assert_receive {:media_publisher, ^publisher, {:clip_complete, ^first_ref}}, 10_000
    first_source_id = source_id(slug)

    second_ref = make_ref()

    assert :ok =
             SlopDimension.Media.FFmpegPublisher.play(
               publisher,
               second_ref,
               SlopDimension.Media.system_card_path(:failure),
               5_000
             )

    assert wait_for_rtsp(slug)

    assert {:ok, playlist} = wait_for_hls(slug)
    assert playlist =~ "#EXTM3U"
    assert playlist =~ "avc1"

    conn = Plug.Test.conn("GET", "/media/hls/channels/#{slug}/index.m3u8")

    conn =
      SlopDimensionWeb.MediaProxyController.show(conn, %{
        "path" => ["channels", slug, "index.m3u8"]
      })

    assert conn.status == 200
    assert conn.resp_body =~ "#EXTM3U"

    [child_path] =
      conn.resp_body
      |> String.split("\n", trim: true)
      |> Enum.filter(&String.starts_with?(&1, "video"))

    %{value: hls_session} = conn.resp_cookies["hlsSession"]

    child_conn =
      Plug.Test.conn("GET", "/media/hls/channels/#{slug}/#{child_path}")
      |> Plug.Test.put_req_cookie("hlsSession", hls_session)

    child_conn =
      SlopDimensionWeb.MediaProxyController.show(child_conn, %{
        "path" => ["channels", slug, child_path]
      })

    assert child_conn.status == 200
    assert child_conn.resp_body =~ "#EXT-X-PART"

    webrtc_conn = Plug.Test.conn("GET", "/media/webrtc/channels/#{slug}/")

    webrtc_conn =
      SlopDimensionWeb.WebRTCProxyController.show(webrtc_conn, %{
        "path" => ["channels", slug]
      })

    assert webrtc_conn.status == 200
    assert webrtc_conn.resp_body =~ ~s(<video id="video")
    assert webrtc_conn.resp_body =~ "reader.js"

    assert_receive {:media_publisher, ^publisher, {:clip_complete, ^second_ref}}, 10_000
    assert source_id(slug) == first_source_id
  end

  defp source_id(slug) do
    %{status: 200, body: body} =
      Req.get!("http://127.0.0.1:9997/v3/paths/get/channels/#{slug}")

    get_in(body, ["source", "id"])
  end

  defp open_port(executable, args) do
    Port.open({:spawn_executable, System.fetch_env!("PATH") |> find_executable!(executable)}, [
      :binary,
      :exit_status,
      :stderr_to_stdout,
      args: args,
      cd: File.cwd!()
    ])
  end

  defp find_executable!(_path, executable),
    do: System.find_executable(executable) || raise("#{executable} is unavailable")

  defp close_port(nil), do: :ok

  defp close_port(port) do
    if Port.info(port), do: Port.close(port)
  rescue
    ArgumentError -> :ok
  end

  defp wait_for_tcp(port, attempts \\ 50)
  defp wait_for_tcp(_port, 0), do: false

  defp wait_for_tcp(port, attempts) do
    case :gen_tcp.connect(~c"127.0.0.1", port, [:binary, active: false], 100) do
      {:ok, socket} ->
        :gen_tcp.close(socket)
        true

      _ ->
        Process.sleep(100)
        wait_for_tcp(port, attempts - 1)
    end
  end

  defp wait_for_rtsp(slug, attempts \\ 30)
  defp wait_for_rtsp(_slug, 0), do: false

  defp wait_for_rtsp(slug, attempts) do
    url = "rtsp://127.0.0.1:8554/channels/#{slug}"

    task =
      Task.async(fn ->
        System.cmd(
          System.find_executable("ffprobe") || "ffprobe",
          [
            "-v",
            "error",
            "-rtsp_transport",
            "tcp",
            "-select_streams",
            "v:0",
            "-show_entries",
            "stream=codec_name,width,height",
            "-of",
            "csv=p=0",
            url
          ],
          stderr_to_stdout: true
        )
      end)

    case Task.yield(task, 2_000) || Task.shutdown(task, :brutal_kill) do
      {:ok, {output, 0}} ->
        output =~ "h264,1280,720"

      _ ->
        Process.sleep(200)
        wait_for_rtsp(slug, attempts - 1)
    end
  end

  defp wait_for_hls(slug, attempts \\ 30)
  defp wait_for_hls(_slug, 0), do: {:error, :timeout}

  defp wait_for_hls(slug, attempts) do
    url = "http://127.0.0.1:8888/channels/#{slug}/index.m3u8"

    case Req.get(url, redirect: true, receive_timeout: 3_000) do
      {:ok, %{status: 200, body: body}} when is_binary(body) and byte_size(body) > 0 ->
        {:ok, body}

      _ ->
        Process.sleep(200)
        wait_for_hls(slug, attempts - 1)
    end
  end
end
