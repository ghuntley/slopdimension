defmodule SlopDimension.Media.FFmpegPublisher do
  use GenServer

  @behaviour SlopDimension.Media.Publisher

  @feeder_timeout_grace_ms 5_000

  @impl true
  def start_channel(owner, url), do: GenServer.start(__MODULE__, {owner, url})

  @impl true
  def play(handle, playback_ref, path, duration_ms),
    do: GenServer.call(handle, {:play, playback_ref, path, duration_ms})

  @impl true
  def interrupt(handle, playback_ref) do
    GenServer.call(handle, {:interrupt, playback_ref})
  catch
    :exit, _reason -> :ok
  end

  @impl true
  def stop(handle) when is_pid(handle) do
    GenServer.stop(handle, :normal)
    :ok
  catch
    :exit, _reason -> :ok
  end

  @impl true
  def init({owner, url}) do
    Process.monitor(owner)

    case open_muxer(url) do
      {:ok, muxer} ->
        {:ok,
         %{
           owner: owner,
           muxer: muxer,
           feeder: nil,
           current: nil,
           forwarded_bytes: 0
         }}

      {:error, reason} ->
        {:stop, reason}
    end
  end

  @impl true
  def handle_call({:play, playback_ref, path, duration_ms}, _from, %{feeder: nil} = state) do
    case open_feeder(path) do
      {:ok, feeder} ->
        timeout =
          Process.send_after(
            self(),
            {:feeder_timeout, playback_ref},
            duration_ms + @feeder_timeout_grace_ms
          )

        {:reply, :ok,
         %{
           state
           | feeder: feeder,
             current: %{ref: playback_ref, timeout: timeout}
         }}

      {:error, reason} ->
        {:reply, {:error, reason}, state}
    end
  end

  def handle_call({:play, _playback_ref, _path, _duration_ms}, _from, state),
    do: {:reply, {:error, :already_playing}, state}

  def handle_call({:interrupt, playback_ref}, _from, state) do
    state =
      case state.current do
        %{ref: ^playback_ref} ->
          cancel_timeout(state.current.timeout)
          close_port(state.feeder)
          %{state | feeder: nil, current: nil}

        _current ->
          state
      end

    {:reply, :ok, state}
  end

  @impl true
  def handle_info({feeder, {:data, data}}, %{feeder: feeder} = state) do
    case Port.command(state.muxer, data) do
      true -> {:noreply, %{state | forwarded_bytes: state.forwarded_bytes + byte_size(data)}}
      false -> stream_failure(state, :muxer_busy)
    end
  rescue
    error -> stream_failure(state, error)
  end

  def handle_info({feeder, {:exit_status, 0}}, %{feeder: feeder, current: current} = state) do
    cancel_timeout(current.timeout)
    send(state.owner, {:media_publisher, self(), {:clip_complete, current.ref}})
    {:noreply, %{state | feeder: nil, current: nil}}
  end

  def handle_info({feeder, {:exit_status, status}}, %{feeder: feeder, current: current} = state) do
    cancel_timeout(current.timeout)
    send(state.owner, {:media_publisher, self(), {:clip_failed, current.ref, status}})
    {:noreply, %{state | feeder: nil, current: nil}}
  end

  def handle_info(
        {:feeder_timeout, playback_ref},
        %{current: %{ref: playback_ref} = current} = state
      ) do
    close_port(state.feeder)
    send(state.owner, {:media_publisher, self(), {:clip_failed, current.ref, :timeout}})
    {:noreply, %{state | feeder: nil, current: nil}}
  end

  def handle_info({:feeder_timeout, _stale_ref}, state), do: {:noreply, state}

  def handle_info({muxer, {:data, _data}}, %{muxer: muxer} = state), do: {:noreply, state}

  def handle_info({muxer, {:exit_status, status}}, %{muxer: muxer} = state),
    do: stream_failure(state, {:muxer_exit, status})

  def handle_info({:DOWN, _ref, :process, owner, _reason}, %{owner: owner} = state),
    do: {:stop, :normal, state}

  def handle_info({_stale_port, {:data, _data}}, state), do: {:noreply, state}
  def handle_info({_stale_port, {:exit_status, _status}}, state), do: {:noreply, state}

  @impl true
  def terminate(_reason, state) do
    if state.current, do: cancel_timeout(state.current.timeout)
    close_port(state.feeder)
    close_port(state.muxer)
    :ok
  end

  defp open_muxer(url) do
    open_port(
      [
        "-hide_banner",
        "-loglevel",
        "error",
        "-fflags",
        "+genpts+discardcorrupt",
        "-dts_delta_threshold",
        "0.01",
        "-probesize",
        "32768",
        "-analyzeduration",
        "0",
        "-f",
        "mpegts",
        "-i",
        "pipe:0",
        "-map",
        "0:v:0",
        "-map",
        "0:a:0",
        "-c:v",
        "copy",
        "-c:a",
        "aac",
        "-b:a",
        "128k",
        "-ar",
        "48000",
        "-ac",
        "2",
        "-f",
        "rtsp",
        "-rtsp_transport",
        "tcp",
        url
      ],
      [:stderr_to_stdout]
    )
  end

  defp open_feeder(path) do
    open_port([
      "-nostdin",
      "-hide_banner",
      "-loglevel",
      "error",
      "-re",
      "-copyts",
      "-start_at_zero",
      "-i",
      path,
      "-map",
      "0:v:0",
      "-map",
      "0:a:0?",
      "-c:v",
      "copy",
      "-c:a",
      "copy",
      "-bsf:v",
      "h264_mp4toannexb",
      "-mpegts_copyts",
      "1",
      "-mpegts_flags",
      "+resend_headers+initial_discontinuity",
      "-muxdelay",
      "0",
      "-muxpreload",
      "0",
      "-f",
      "mpegts",
      "pipe:1"
    ])
  end

  defp open_port(args, extra_options \\ []) do
    executable = System.find_executable("ffmpeg") || "ffmpeg"

    {:ok,
     Port.open(
       {:spawn_executable, executable},
       [:binary, :exit_status, :use_stdio, args: args] ++ extra_options
     )}
  rescue
    error -> {:error, error}
  end

  defp stream_failure(state, reason) do
    send(state.owner, {:media_publisher, self(), {:stream_failed, reason}})
    {:stop, :normal, state}
  end

  defp cancel_timeout(timeout) do
    Process.cancel_timer(timeout, async: false, info: false)
    :ok
  end

  defp close_port(nil), do: :ok

  defp close_port(port) when is_port(port) do
    if Port.info(port), do: Port.close(port)
    :ok
  rescue
    ArgumentError -> :ok
  end
end
