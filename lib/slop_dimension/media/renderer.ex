defmodule SlopDimension.Media.Renderer do
  @moduledoc false

  @callback render(map(), Path.t(), keyword()) :: :ok | {:error, atom()}

  def module do
    Application.get_env(:slop_dimension, :media_renderer, SlopDimension.Media.ReactorRenderer)
  end
end
