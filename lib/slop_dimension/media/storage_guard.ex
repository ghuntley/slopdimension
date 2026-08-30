defmodule SlopDimension.Media.StorageGuard do
  use GenServer

  def start_link(_), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @impl true
  def init(:ok) do
    if SlopDimension.Media.storage_required?() do
      SlopDimension.Media.Storage.validate_root!()
      validate_executable!("ffmpeg")
      validate_executable!("ffprobe")

      if SlopDimension.Media.encoder_enabled?() do
        validate_reactor_runtime!()
      end

      font = Application.fetch_env!(:slop_dimension, :media_font_path)
      unless File.regular?(font), do: raise("MEDIA_FONT_PATH does not point to a readable font")
    end

    {:ok, %{}}
  end

  defp validate_executable!(name) do
    unless System.find_executable(name), do: raise("#{name} is required on media nodes")
  end

  defp validate_reactor_runtime! do
    python = Application.fetch_env!(:slop_dimension, :reactor_python_executable)
    script = Application.fetch_env!(:slop_dimension, :reactor_renderer_script)

    unless File.regular?(script), do: raise("Reactor renderer script is missing")

    case System.cmd(python, ["-c", "import reactor_sdk"], stderr_to_stdout: true) do
      {_, 0} -> :ok
      _other -> raise("reactor-sdk is required on media encoder nodes")
    end

    unless SlopDimension.Media.reactor_configured?() do
      raise "REACTOR_API_KEY is required on media encoder nodes"
    end
  rescue
    ErlangError -> raise("REACTOR_PYTHON_EXECUTABLE is not executable")
  end
end
