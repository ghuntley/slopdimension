defmodule SlopDimension.Moderation.InferenceCredentials do
  import Ecto.Query, warn: false

  alias SlopDimension.Moderation.{EncryptedInferenceCredential, InferenceConfig}
  alias SlopDimension.Repo

  @refresh_window_seconds 300

  def fetch_active do
    Repo.transaction(fn ->
      case Repo.one(
             from config in InferenceConfig, where: config.singleton == true, lock: "FOR UPDATE"
           ) do
        %InferenceConfig{} = config -> resolve_locked(config)
        nil -> {:error, :inference_not_configured}
      end
    end)
    |> unwrap_transaction()
  end

  def decrypt(%InferenceConfig{} = config), do: EncryptedInferenceCredential.decrypt(config)

  def credential_expiry(credentials) do
    case Map.get(credentials, "expires_at") do
      value when is_binary(value) ->
        case DateTime.from_iso8601(value) do
          {:ok, expires_at, _offset} -> {:ok, DateTime.truncate(expires_at, :second)}
          _other -> {:error, :invalid_credential_expiry}
        end

      _other ->
        {:error, :invalid_credential_expiry}
    end
  end

  defp resolve_locked(config) do
    with true <- InferenceConfig.connected?(config),
         {:ok, credentials} <- EncryptedInferenceCredential.decrypt(config),
         {:ok, expires_at} <- credential_expiry(credentials) do
      if DateTime.diff(expires_at, DateTime.utc_now(:second), :second) <= @refresh_window_seconds do
        refresh_locked(config, credentials)
      else
        {:ok, %{model: config.model, credentials: credentials}}
      end
    else
      false -> {:error, :inference_not_connected}
      {:error, reason} -> {:error, reason}
    end
  end

  defp refresh_locked(config, credentials) do
    oauth =
      Application.get_env(
        :slop_dimension,
        :inference_oauth_client,
        SlopDimension.Moderation.InferenceOAuth
      )

    case oauth.refresh(Map.get(credentials, "refresh")) do
      {:ok, refreshed} ->
        now = DateTime.utc_now(:second)

        with {:ok, expires_at} <- credential_expiry(refreshed),
             attrs <-
               refreshed
               |> EncryptedInferenceCredential.encrypt()
               |> Map.merge(%{
                 credential_expires_at: expires_at,
                 last_refreshed_at: now,
                 last_error_code: nil
               }),
             {:ok, updated} <- config |> InferenceConfig.changeset(attrs) |> Repo.update() do
          {:ok, %{model: updated.model, credentials: refreshed}}
        else
          _other -> {:error, :credential_persistence_failed}
        end

      {:error, :credential_rejected} ->
        _updated = clear_credentials(config, "credential_rejected")
        {:error, :inference_reauthentication_required}

      {:error, _reason} ->
        _updated =
          config
          |> InferenceConfig.changeset(%{last_error_code: "refresh_unavailable"})
          |> Repo.update()

        {:error, :inference_unavailable}
    end
  end

  defp clear_credentials(config, error_code) do
    config
    |> InferenceConfig.changeset(%{
      credential_ciphertext: nil,
      credential_nonce: nil,
      credential_auth_tag: nil,
      credential_key_version: nil,
      credential_expires_at: nil,
      last_error_code: error_code
    })
    |> Repo.update()
  end

  defp unwrap_transaction({:ok, result}), do: result
  defp unwrap_transaction({:error, _reason}), do: {:error, :inference_unavailable}
end
