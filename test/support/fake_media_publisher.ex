defmodule SlopDimension.FakeMediaPublisher do
  @behaviour SlopDimension.Media.Publisher

  @impl true
  def start_channel(owner, url) do
    handle = make_ref()

    if pid = Application.get_env(:slop_dimension, :fake_media_test_pid) do
      send(pid, {:publisher_started, owner, url, handle})
    end

    {:ok, handle}
  end

  @impl true
  def play(handle, playback_ref, path, duration_ms) do
    if pid = Application.get_env(:slop_dimension, :fake_media_test_pid) do
      send(pid, {:publisher_play, handle, playback_ref, path, duration_ms})
    end

    :ok
  end

  @impl true
  def interrupt(handle, playback_ref) do
    if pid = Application.get_env(:slop_dimension, :fake_media_test_pid) do
      send(pid, {:publisher_interrupted, handle, playback_ref})
    end

    :ok
  end

  @impl true
  def stop(handle) do
    if pid = Application.get_env(:slop_dimension, :fake_media_test_pid) do
      send(pid, {:publisher_stopped, handle})
    end

    :ok
  end
end
