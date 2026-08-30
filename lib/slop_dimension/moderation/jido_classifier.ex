defmodule SlopDimension.Moderation.JidoClassifier do
  @behaviour SlopDimension.Moderation.Classifier

  alias Jido.Agent.WorkerPool
  alias SlopDimension.Moderation.Classification

  @impl true
  def classify(nickname, body, opts) do
    request_id = Base.url_encode64(:crypto.strong_rand_bytes(18), padding: false)
    timeout = Keyword.get(opts, :timeout, 3_000)

    signal =
      Jido.Signal.new!(
        "moderation.classify",
        %{
          request_id: request_id,
          nickname: nickname,
          body: body,
          timeout: max(timeout - 350, 250)
        },
        source: "/slop_dimension/chat"
      )

    try do
      case WorkerPool.call(SlopDimension.Jido, :content_moderators, signal,
             timeout: timeout,
             call_timeout: timeout
           ) do
        {:ok, %{state: %{request_id: ^request_id} = state}} -> decision_from_state(state)
        {:ok, %{request_id: ^request_id} = state} -> decision_from_state(state)
        {:error, _reason} -> {:error, :classifier_unavailable}
        _other -> {:error, :classifier_unavailable}
      end
    catch
      :exit, _reason -> {:error, :classifier_unavailable}
    end
  end

  defp decision_from_state(state) do
    if state.outcome == :classifier_error do
      {:error, :classifier_unavailable}
    else
      {:ok,
       struct!(Classification, %{
         outcome: state.outcome,
         category: state.category,
         flags: state.flags,
         confidence: state.confidence,
         policy_version: state.policy_version,
         model: state.model,
         latency_ms: state.latency_ms
       })}
    end
  end
end
