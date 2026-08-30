defmodule SlopDimension.TestInferenceOAuth do
  def request_device_code do
    notify(:request_device_code)

    {:ok,
     %{
       device_auth_id: "test-device-auth-id",
       user_code: "ABCD-EFGH",
       interval_seconds: 5,
       verification_url: "https://auth.openai.test/codex/device"
     }}
  end

  def poll_device_code(device_auth_id, user_code) do
    notify({:poll_device_code, device_auth_id, user_code})

    Application.get_env(
      :slop_dimension,
      :test_inference_poll_result,
      {:pending, :authorization_pending}
    )
  end

  def exchange_code(authorization_code, code_verifier) do
    notify({:exchange_code, authorization_code, code_verifier})
    {:ok, credentials()}
  end

  def refresh(refresh_token) do
    notify({:refresh, refresh_token})

    {:ok,
     credentials()
     |> Map.put("access", "rotated-access-token")
     |> Map.put("refresh", "rotated-refresh-token")}
  end

  def revoke(credentials) do
    notify({:revoke, Map.get(credentials, "refresh")})
    Application.get_env(:slop_dimension, :test_inference_revoke_result, :ok)
  end

  def credentials do
    %{
      "access" => "private-access-token",
      "refresh" => "private-refresh-token",
      "account_id" => "private-account-id",
      "expires_at" => DateTime.utc_now(:second) |> DateTime.add(1, :hour) |> DateTime.to_iso8601()
    }
  end

  defp notify(message) do
    if pid = Application.get_env(:slop_dimension, :test_inference_pid), do: send(pid, message)
  end
end

defmodule SlopDimension.TestInferenceProvider do
  alias SlopDimension.Moderation.Classification

  def classify(nickname, body, model, credentials, opts) do
    if pid = Application.get_env(:slop_dimension, :test_inference_pid) do
      send(pid, {:inference_classified, nickname, body, model, credentials, opts})
    end

    Application.get_env(
      :slop_dimension,
      :test_inference_provider_result,
      {:ok,
       %Classification{
         outcome: :allowed,
         category: "safe",
         flags: [],
         confidence: 99,
         policy_version: Classification.policy_version(),
         model: "openai_codex:#{model}",
         latency_ms: 1
       }}
    )
  end
end
