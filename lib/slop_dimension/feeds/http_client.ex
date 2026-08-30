defmodule SlopDimension.Feeds.HTTPClient do
  @user_agent "SlopDimension/0.1 feed reader contact ghuntley@ghuntley.com"

  def fetch(url, headers \\ [], allowed_hosts \\ ["www.abc.net.au"]) do
    headers = [{"user-agent", @user_agent} | headers]

    with {:ok, uri} <- allowed_uri(url, allowed_hosts),
         {:ok, response} <-
           Req.get(URI.to_string(uri),
             headers: headers,
             redirect: true,
             max_redirects: 3,
             receive_timeout: 15_000
           ),
         :ok <- validate_final_url(response, allowed_hosts) do
      {:ok, response}
    end
  end

  defp allowed_uri(url, allowed_hosts) do
    case URI.parse(url) do
      %URI{scheme: "https", host: host} = uri ->
        if host in allowed_hosts, do: {:ok, uri}, else: {:error, :disallowed_url}

      _ ->
        {:error, :disallowed_url}
    end
  end

  defp validate_final_url(%Req.Response{private: private}, allowed_hosts) do
    case private[:redirect_history] do
      nil ->
        :ok

      history when is_list(history) ->
        if Enum.all?(history, &allowed_redirect?(&1, allowed_hosts)),
          do: :ok,
          else: {:error, :disallowed_redirect}
    end
  end

  defp allowed_redirect?(url, allowed_hosts) when is_binary(url),
    do: match?({:ok, _}, allowed_uri(url, allowed_hosts))

  defp allowed_redirect?(_, _), do: false
end
