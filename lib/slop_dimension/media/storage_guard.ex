defmodule SlopDimension.Media.StorageGuard do
  use GenServer

  def start_link(_), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @impl true
  def init(:ok) do
    if SlopDimension.Media.storage_required?() do
      SlopDimension.Media.Storage.validate_root!()
      validate_executable!("ffmpeg")
      validate_executable!("ffprobe")

      font = Application.fetch_env!(:slop_dimension, :media_font_path)
      unless File.regular?(font), do: raise("MEDIA_FONT_PATH does not point to a readable font")
    end

    {:ok, %{}}
  end

  defp validate_executable!(name) do
    unless System.find_executable(name), do: raise("#{name} is required on media nodes")
  end
end
