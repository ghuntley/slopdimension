defmodule SlopDimension.ReactorRendererTest do
  use ExUnit.Case, async: false

  test "terminates the renderer subprocess on timeout" do
    directory =
      Path.join(
        System.tmp_dir!(),
        "slop-dimension-reactor-timeout-#{System.unique_integer([:positive, :monotonic])}"
      )

    File.mkdir_p!(directory)
    on_exit(fn -> File.rm_rf!(directory) end)

    script = Path.join(directory, "renderer")
    pid_path = Path.join(directory, "renderer.pid")
    output = Path.join(directory, "recording.ts")

    File.write!(
      script,
      "#!/bin/sh\nprintf '%s' \"$$\" > \"$REACTOR_TEST_PID_PATH\"\nexec sleep 60\n"
    )

    File.chmod!(script, 0o700)

    previous_script = Application.get_env(:slop_dimension, :reactor_renderer_script)
    previous_python = Application.get_env(:slop_dimension, :reactor_python_executable)
    previous_pid_path = System.get_env("REACTOR_TEST_PID_PATH")

    Application.put_env(:slop_dimension, :reactor_renderer_script, "ignored")
    Application.put_env(:slop_dimension, :reactor_python_executable, script)
    System.put_env("REACTOR_TEST_PID_PATH", pid_path)

    on_exit(fn ->
      Application.put_env(:slop_dimension, :reactor_renderer_script, previous_script)
      Application.put_env(:slop_dimension, :reactor_python_executable, previous_python)

      if previous_pid_path,
        do: System.put_env("REACTOR_TEST_PID_PATH", previous_pid_path),
        else: System.delete_env("REACTOR_TEST_PID_PATH")
    end)

    assert {:error, :renderer_timeout} =
             SlopDimension.Media.ReactorRenderer.render(%{"beats" => []}, output, timeout: 100)

    pid = pid_path |> File.read!() |> String.to_integer()
    refute process_running?(pid)
  end

  @tag :reactor_integration
  test "LongLive renders and downloads a recording" do
    directory =
      Path.join(
        System.tmp_dir!(),
        "slop-dimension-reactor-#{System.unique_integer([:positive, :monotonic])}"
      )

    File.mkdir_p!(directory)
    on_exit(fn -> File.rm_rf!(directory) end)
    output = Path.join(directory, "recording.ts")

    storyboard = %{
      "version" => 1,
      "seed" => 42,
      "target_chunks" => 7,
      "beats" => [
        %{
          "kind" => "opening",
          "at_chunk" => 0,
          "prompt" => "A peaceful paper-cut meadow under warm cinematic morning light"
        },
        %{
          "kind" => "shot",
          "at_chunk" => 2,
          "prompt" => "The camera slowly glides toward colorful abstract flowers"
        },
        %{
          "kind" => "shot",
          "at_chunk" => 4,
          "prompt" => "A bright fruit-animal finale fills the frame"
        }
      ]
    }

    assert :ok = SlopDimension.Media.ReactorRenderer.render(storyboard, output, timeout: 300_000)
    assert File.regular?(output)
    assert File.stat!(output).size > 0
  end

  defp process_running?(pid) do
    case System.cmd(System.find_executable("kill") || "/bin/kill", ["-0", Integer.to_string(pid)],
           stderr_to_stdout: true
         ) do
      {_output, 0} -> true
      {_output, _status} -> false
    end
  end
end
