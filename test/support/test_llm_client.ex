defmodule SlopDimension.TestLLMClient do
  alias SlopDimension.Moderation.Classification

  def classify(_nickname, "[llm-reject]" <> _rest, _opts) do
    {:ok,
     %Classification{
       outcome: :rejected,
       category: "spam_or_scam",
       flags: ["spam_or_scam"],
       confidence: 98,
       policy_version: Classification.policy_version(),
       model: "test:llm",
       latency_ms: 1
     }}
  end

  def classify(_nickname, "[llm-error]" <> _rest, _opts), do: {:error, :provider_down}

  def classify(_nickname, _body, _opts) do
    {:ok,
     %Classification{
       outcome: :allowed,
       category: "safe",
       flags: [],
       confidence: 99,
       policy_version: Classification.policy_version(),
       model: "test:llm",
       latency_ms: 1
     }}
  end
end
