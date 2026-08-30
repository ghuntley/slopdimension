defmodule SlopDimension.Moderation.ClassifyAction do
  use Jido.Action,
    name: "classify_chat_content",
    description: "Returns a schema-constrained family-safe chat decision",
    schema:
      Zoi.object(%{
        request_id: Zoi.string(),
        nickname: Zoi.string(),
        body: Zoi.string(),
        timeout: Zoi.integer() |> Zoi.default(2_500)
      })

  alias SlopDimension.Moderation.Classification

  @impl Jido.Action
  def run(params, _context) do
    client =
      Application.get_env(
        :slop_dimension,
        :moderation_llm_client,
        SlopDimension.Moderation.JidoLLMClient
      )

    case client.classify(params.nickname, params.body, timeout: params.timeout) do
      {:ok, %Classification{} = decision} ->
        {:ok, decision |> Map.from_struct() |> Map.put(:request_id, params.request_id)}

      {:error, _reason} ->
        {:ok,
         %{
           request_id: params.request_id,
           outcome: :classifier_error,
           category: "unavailable",
           flags: [],
           confidence: 0,
           policy_version: Classification.policy_version(),
           model: "unavailable",
           latency_ms: 0
         }}
    end
  end
end
