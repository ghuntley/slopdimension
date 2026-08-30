defmodule SlopDimensionWeb.MediaProxyController do
  use SlopDimensionWeb, :controller

  alias SlopDimension.Chat

  def show(conn, %{"path" => ["channels", slug | _rest] = parts}) do
    if Chat.get_public_channel_by_slug(slug) &&
         Enum.all?(parts, &(&1 =~ ~r/^[A-Za-z0-9_.-]+$/)) do
      path = Enum.join(parts, "/")
      query = if conn.query_string == "", do: "", else: "?" <> conn.query_string
      url = "http://127.0.0.1:8888/" <> path <> query

      case Req.get(url, receive_timeout: 15_000) do
        {:ok, response} ->
          conn
          |> maybe_content_type(response)
          |> put_resp_header("cache-control", "no-store")
          |> send_resp(response.status, response.body)

        {:error, _reason} ->
          send_resp(conn, 503, "Media feed unavailable")
      end
    else
      send_resp(conn, 404, "Not found")
    end
  end

  def show(conn, _params), do: send_resp(conn, 404, "Not found")

  defp maybe_content_type(conn, response) do
    case get_in(response.headers, ["content-type"]) do
      [type | _] -> put_resp_header(conn, "content-type", type)
      type when is_binary(type) -> put_resp_header(conn, "content-type", type)
      _ -> conn
    end
  end
end
