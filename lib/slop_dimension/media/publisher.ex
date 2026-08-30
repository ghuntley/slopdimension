defmodule SlopDimension.Media.Publisher do
  @moduledoc false

  @callback start_channel(pid(), String.t()) :: {:ok, term()} | {:error, term()}
  @callback play(term(), reference(), Path.t(), pos_integer()) :: :ok | {:error, term()}
  @callback interrupt(term(), reference()) :: :ok
  @callback stop(term()) :: :ok

  def module do
    Application.get_env(
      :slop_dimension,
      :media_publisher,
      SlopDimension.Media.FFmpegPublisher
    )
  end
end
