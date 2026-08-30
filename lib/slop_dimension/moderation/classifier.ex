defmodule SlopDimension.Moderation.Classifier do
  alias SlopDimension.Moderation.Classification

  @callback classify(String.t(), String.t(), keyword()) ::
              {:ok, Classification.t()} | {:error, term()}
end
