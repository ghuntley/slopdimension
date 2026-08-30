defmodule SlopDimension.Media.FFmpegPublisher do
  @behaviour SlopDimension.Media.Publisher

  @impl true
  def start(path, url, loop?) do
    loop_args = if loop?, do: ["-stream_loop", "-1"], else: []
    executable = System.find_executable("ffmpeg") || "ffmpeg"

    port =
      Port.open({:spawn_executable, executable}, [
        :binary,
        :exit_status,
        :stderr_to_stdout,
        args:
          ["-nostdin", "-loglevel", "error", "-re"] ++
            loop_args ++
            ["-i", path, "-c", "copy", "-f", "rtsp", "-rtsp_transport", "tcp", url]
      ])

    {:ok, port}
  rescue
    error -> {:error, error}
  end

  @impl true
  def stop(port) when is_port(port) do
    if Port.info(port), do: Port.close(port)
    :ok
  rescue
    ArgumentError -> :ok
  end
end
