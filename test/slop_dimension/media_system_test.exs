defmodule SlopDimension.MediaSystemTest do
  use SlopDimension.DataCase, async: false

  @moduletag :media_system

  test "MediaMTX accepts the idle actor publication over RTSP and produces HLS" do
    File.mkdir_p!(SlopDimension.Media.Storage.root())
    SlopDimension.Media.ensure_system_cards()

    mediamtx = open_port("mediamtx", ["mediamtx.yml"])
    on_exit(fn -> close_port(mediamtx) end)
    assert wait_for_tcp(8554)
    assert {:ok, %{status: 200, body: metrics}} = Req.get("http://127.0.0.1:9998/metrics")
    assert metrics =~ "# Paths"
    assert {:ok, %{status: 200}} = Req.get("http://127.0.0.1:9997/v3/paths/list")

    {:ok, channel} =
      SlopDimension.Chat.create_channel(%{
        name: "System #{System.unique_integer([:positive])}"
      })

    slug = channel.slug
    rtsp_url = "rtsp://encoder:development-only-change-me@127.0.0.1:8554/channels/#{slug}"

    publisher =
      open_port("ffmpeg", [
        "-nostdin",
        "-loglevel",
        "error",
        "-re",
        "-stream_loop",
        "-1",
        "-i",
        SlopDimension.Media.system_card_path(:idle),
        "-c",
        "copy",
        "-f",
        "rtsp",
        "-rtsp_transport",
        "tcp",
        rtsp_url
      ])

    on_exit(fn -> close_port(publisher) end)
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
