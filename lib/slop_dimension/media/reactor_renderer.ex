defmodule SlopDimension.Media.ReactorRenderer do
  @moduledoc false
  @behaviour SlopDimension.Media.Renderer

  @impl true
  def render(storyboard, output_path, opts) do
    timeout = Keyword.get(opts, :timeout, render_timeout_ms())
    input_path = output_path <> ".storyboard.json"
    script = Application.fetch_env!(:slop_dimension, :reactor_renderer_script)
    python = Application.fetch_env!(:slop_dimension, :reactor_python_executable)

    File.write!(input_path, Jason.encode!(storyboard), [:exclusive])

    try do
      run_port(python, [script, input_path, output_path], timeout)
    after
      File.rm(input_path)
    end
  rescue
    _error -> {:error, :renderer_unavailable}
  end

  defp run_port(executable, args, timeout) do
    executable = System.find_executable(executable) || executable

    port =
      Port.open(
        {:spawn_executable, executable},
        [:binary, :exit_status, :use_stdio, :stderr_to_stdout, args: args]
      )

    timer = Process.send_after(self(), {:reactor_renderer_timeout, port}, timeout)
    await_port(port, timer, "")
  end

  defp await_port(port, timer, output) do
    receive do
      {^port, {:data, data}} ->
        await_port(port, timer, bounded_output(output <> data))

      {^port, {:exit_status, 0}} ->
        Process.cancel_timer(timer, async: false, info: false)
        :ok

      {^port, {:exit_status, _status}} ->
        Process.cancel_timer(timer, async: false, info: false)
        {:error, error_code(output)}

      {:reactor_renderer_timeout, ^port} ->
        terminate_port(port)
        {:error, :renderer_timeout}
    end
  end

  defp terminate_port(port) do
    os_pid =
      case Port.info(port, :os_pid) do
        {:os_pid, pid} -> pid
        nil -> nil
      end

    if Port.info(port), do: Port.close(port)

    if is_integer(os_pid) do
      kill = System.find_executable("kill") || "/bin/kill"
      _ = System.cmd(kill, ["-TERM", Integer.to_string(os_pid)], stderr_to_stdout: true)
    end

    :ok
  end

  defp bounded_output(output), do: String.slice(output, -1_000, 1_000)

  defp error_code(output) do
    output
    |> String.split("\n", trim: true)
    |> Enum.reverse()
    |> Enum.find_value(:renderer_failed, fn line ->
      case Jason.decode(line) do
        {:ok, %{"error" => error}} when is_binary(error) -> known_error(error)
        _other -> nil
      end
    end)
  end

  defp known_error(error)
       when error in [
              "authentication_failed",
              "billing_unavailable",
              "content_rejected",
              "rate_limited",
              "renderer_timeout"
            ],
       do: String.to_existing_atom(error)

  defp known_error(_error), do: :renderer_failed

  defp render_timeout_ms,
    do: Application.get_env(:slop_dimension, :reactor_render_timeout_ms, 300_000)
end
