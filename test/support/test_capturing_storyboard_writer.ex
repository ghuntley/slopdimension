defmodule SlopDimension.TestCapturingStoryboardWriter do
  @behaviour SlopDimension.Media.StoryboardWriter

  @impl true
  def write(content, kind, opts) do
    send(
      Application.fetch_env!(:slop_dimension, :storyboard_capture_pid),
      {:storyboard_write, content, kind, opts}
    )

    {:ok, %{object: %{"captured" => true}, model: "test:capture"}}
  end
end
