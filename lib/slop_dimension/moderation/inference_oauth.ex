defmodule SlopDimension.Moderation.InferenceOAuth do
  @client_id "app_EMoamEEZ73f0CkXaXp7hrann"
  @default_auth_base_url "https://auth.openai.com"
  @verification_path "/codex/device"
  @device_redirect_path "/deviceauth/callback"

  def request_device_code do
    with {:ok, response} <-
           request(:post, "/api/accounts/deviceauth/usercode", json: %{client_id: @client_id}),
         true <- response.status in 200..299,
         {:ok, device_auth_id} <- required_string(response.body, "device_auth_id"),
         {:ok, user_code} <- required_string(response.body, "user_code"),
         {:ok, interval} <- parse_interval(response.body["interval"]) do
      {:ok,
       %{
         device_auth_id: device_auth_id,
         user_code: user_code,
         interval_seconds: interval,
         verification_url: auth_base_url() <> @verification_path
       }}
    else
      false -> {:error, :device_login_unavailable}
      {:error, reason} -> {:error, reason}
    end
  end

  def poll_device_code(device_auth_id, user_code) do
    with {:ok, response} <-
           request(:post, "/api/accounts/deviceauth/token",
             json: %{device_auth_id: device_auth_id, user_code: user_code}
           ) do
      cond do
        response.status in 200..299 ->
          with {:ok, authorization_code} <- required_string(response.body, "authorization_code"),
               {:ok, code_verifier} <- required_string(response.body, "code_verifier") do
            {:ok, %{authorization_code: authorization_code, code_verifier: code_verifier}}
          end

        response.status in [403, 404] ->
          {:pending, :authorization_pending}

        error_code(response.body) == "deviceauth_authorization_pending" ->
          {:pending, :authorization_pending}

        error_code(response.body) == "slow_down" ->
          {:pending, :slow_down}

        true ->
          {:error, :device_login_failed}
      end
    end
  end

  def exchange_code(authorization_code, code_verifier) do
    with {:ok, response} <-
           request(:post, "/oauth/token",
             form: [
               grant_type: "authorization_code",
               code: authorization_code,
               redirect_uri: auth_base_url() <> @device_redirect_path,
               client_id: @client_id,
               code_verifier: code_verifier
             ]
           ),
         true <- response.status in 200..299,
         {:ok, credentials} <- credentials_from_body(response.body) do
      {:ok, credentials}
    else
      false -> {:error, :token_exchange_failed}
      {:error, reason} -> {:error, reason}
    end
  end

  def refresh(refresh_token) when is_binary(refresh_token) do
    with {:ok, response} <-
           request(:post, "/oauth/token",
             form: [
               grant_type: "refresh_token",
               refresh_token: refresh_token,
               client_id: @client_id
             ]
           ) do
      cond do
        response.status in 200..299 -> credentials_from_body(response.body)
        response.status in [400, 401, 403] -> {:error, :credential_rejected}
        true -> {:error, :refresh_unavailable}
      end
    end
  end

  def revoke(credentials) when is_map(credentials) do
    token = credentials["refresh"] || credentials[:refresh]

    if is_binary(token) and token != "" do
      with {:ok, response} <-
             request(:post, "/oauth/revoke",
               json: %{
                 token: token,
                 token_type_hint: "refresh_token",
                 client_id: @client_id
               },
               receive_timeout: 10_000
             ),
           true <- response.status in 200..299 do
        :ok
      else
        _other -> {:error, :revocation_failed}
      end
    else
      :ok
    end
  end

  defp credentials_from_body(body) when is_map(body) do
    with {:ok, access} <- required_string(body, "access_token"),
         {:ok, refresh} <- required_string(body, "refresh_token"),
         account_id when is_binary(account_id) <-
           ReqLLM.Providers.OpenAICodex.account_id_from_token(access),
         {:ok, expires_at} <- expires_at(body, access) do
      {:ok,
       %{
         "access" => access,
         "refresh" => refresh,
         "account_id" => account_id,
         "expires_at" => DateTime.to_iso8601(expires_at)
       }}
    else
      nil -> {:error, :missing_chatgpt_account}
      {:error, reason} -> {:error, reason}
    end
  end

  defp credentials_from_body(_body), do: {:error, :invalid_token_response}

  defp expires_at(%{"expires_in" => seconds}, _access) when is_number(seconds) do
    {:ok, DateTime.add(DateTime.utc_now(:second), round(seconds), :second)}
  end

  defp expires_at(_body, access) do
    with [_header, payload, _signature] <- String.split(access, "."),
         {:ok, decoded} <- Base.url_decode64(payload, padding: false),
         {:ok, %{"exp" => exp}} when is_integer(exp) <- Jason.decode(decoded),
         %DateTime{} = expires_at <- DateTime.from_unix!(exp) do
      {:ok, expires_at}
    else
      _other -> {:error, :missing_token_expiry}
    end
  end

  defp request(method, path, options) do
    request_options =
      [
        method: method,
        url: auth_base_url() <> path,
        receive_timeout: 15_000,
        retry: false
      ] ++ options ++ Application.get_env(:slop_dimension, :inference_oauth_req_options, [])

    case Req.request(request_options) do
      {:ok, response} -> {:ok, response}
      {:error, _exception} -> {:error, :oauth_unavailable}
    end
  end

  defp auth_base_url do
    Application.get_env(:slop_dimension, :inference_auth_base_url, @default_auth_base_url)
    |> String.trim_trailing("/")
  end

  defp required_string(map, key) when is_map(map) do
    case Map.get(map, key) do
      value when is_binary(value) and value != "" -> {:ok, value}
      _other -> {:error, :invalid_oauth_response}
    end
  end

  defp required_string(_map, _key), do: {:error, :invalid_oauth_response}

  defp parse_interval(value) when is_integer(value) and value >= 1, do: {:ok, value}

  defp parse_interval(value) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {interval, ""} when interval >= 1 -> {:ok, interval}
      _other -> {:error, :invalid_oauth_response}
    end
  end

  defp parse_interval(_value), do: {:error, :invalid_oauth_response}

  defp error_code(%{"error" => %{"code" => code}}) when is_binary(code), do: code
  defp error_code(%{"error" => code}) when is_binary(code), do: code
  defp error_code(%{"code" => code}) when is_binary(code), do: code
  defp error_code(_body), do: nil
end
