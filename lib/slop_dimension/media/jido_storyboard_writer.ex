defmodule SlopDimension.Media.JidoStoryboardWriter do
  @moduledoc false

  alias Jido.Agent.WorkerPool

  def write(content, kind, opts \\ []) do
    request_id = Base.url_encode64(:crypto.strong_rand_bytes(18), padding: false)
    timeout = Keyword.get(opts, :timeout, 30_000)
    creative_direction = Keyword.fetch!(opts, :creative_direction)

    signal =
      Jido.Signal.new!(
        "media.storyboard.write",
        %{
          request_id: request_id,
          content: content,
          kind: kind,
          creative_direction: creative_direction,
          timeout: max(timeout - 1_000, 1_000)
        },
        source: "/slop_dimension/media"
      )

    try do
      case WorkerPool.call(SlopDimension.Jido, :video_storyboarders, signal,
             timeout: timeout,
             call_timeout: timeout
           ) do
        {:ok, %{state: %{request_id: ^request_id, error: nil} = state}} ->
          {:ok, %{object: state.result, model: state.model}}

        {:ok, %{request_id: ^request_id, error: nil} = state} ->
          {:ok, %{object: state.result, model: state.model}}

        _other ->
          {:error, :storyboard_unavailable}
      end
    catch
      :exit, _reason -> {:error, :storyboard_unavailable}
    end
  end
end
