defmodule SlopDimension.TestFailingMediaRenderer do
  @behaviour SlopDimension.Media.Renderer

  @impl true
  def render(_storyboard, _output_path, _opts), do: {:error, :renderer_failed}
end
