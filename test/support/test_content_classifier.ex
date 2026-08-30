defmodule SlopDimension.TestContentClassifier do
  @behaviour SlopDimension.Moderation.Classifier

  alias SlopDimension.Moderation.Classification

  def classify(_nickname, "[classifier-error]" <> _rest, _opts),
    do: {:error, :classifier_unavailable}

  def classify(_nickname, "[reject]" <> _rest, _opts) do
    {:ok,
     %Classification{
       outcome: :rejected,
       category: "profanity_or_mature",
       flags: ["profanity_or_mature"],
       confidence: 99,
       policy_version: Classification.policy_version(),
       model: "test:classifier",
       latency_ms: 1
     }}
  end

  def classify(_nickname, _body, _opts) do
    {:ok,
     %Classification{
       outcome: :allowed,
       category: "safe",
       flags: [],
       confidence: 99,
       policy_version: Classification.policy_version(),
       model: "test:classifier",
       latency_ms: 1
     }}
  end
end
