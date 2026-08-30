defmodule SlopDimension.Moderation.JidoLLMClient do
  alias SlopDimension.Moderation.InferenceCredentials

  def classify(nickname, body, opts) do
    provider =
      Application.get_env(
        :slop_dimension,
        :inference_provider_client,
        SlopDimension.Moderation.InferenceProvider
      )

    with {:ok, %{model: model, credentials: credentials}} <- InferenceCredentials.fetch_active() do
      provider.classify(nickname, body, model, credentials, opts)
    end
  end
end
