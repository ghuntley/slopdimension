defmodule SlopDimension.FakeMediaPublisher do
  @behaviour SlopDimension.Media.Publisher

  @impl true
  def start(path, url, loop?) do
    if pid = Application.get_env(:slop_dimension, :fake_media_test_pid) do
      send(pid, {:publisher_started, path, url, loop?})
    end

    {:ok, make_ref()}
  end

  @impl true
  def stop(_handle), do: :ok
end
