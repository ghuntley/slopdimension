defmodule SlopDimension.Media.Publisher do
  @moduledoc false

  @callback start(Path.t(), String.t(), boolean()) :: {:ok, term()} | {:error, term()}
  @callback stop(term()) :: :ok

  def module do
    Application.get_env(
      :slop_dimension,
      :media_publisher,
      SlopDimension.Media.FFmpegPublisher
    )
  end
end
