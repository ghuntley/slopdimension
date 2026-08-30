defmodule SlopDimensionWeb.WebRTCProxyController do
  use SlopDimensionWeb, :controller

  alias SlopDimension.Chat

  @forward_request_headers ~w(accept content-type if-match authorization)
  @forward_response_headers ~w(content-type accept-patch etag link)

  def show(conn, %{"path" => ["channels", slug | _rest] = parts}) do
    if Chat.get_public_channel_by_slug(slug) && safe_parts?(parts) do
      with {:ok, body, conn} <- consume_body(conn),
           {:ok, response} <- request_upstream(conn, parts, body) do
        conn
        |> forward_headers(response)
        |> put_resp_header("cache-control", "no-store")
        |> send_resp(response.status, response.body)
      else
        _ -> send_resp(conn, 503, "WebRTC feed unavailable")
      end
    else
      send_resp(conn, 404, "Not found")
    end
  end

  def show(conn, _params), do: send_resp(conn, 404, "Not found")

  defp request_upstream(conn, parts, body) do
    path =
      Enum.join(parts, "/") <> if(String.ends_with?(conn.request_path, "/"), do: "/", else: "")

    query = if conn.query_string == "", do: "", else: "?" <> conn.query_string

    Req.request(
      method: conn.method |> String.downcase() |> String.to_existing_atom(),
      url: "http://127.0.0.1:8889/" <> path <> query,
      body: body,
      headers: request_headers(conn),
      redirect: false,
      decode_body: false,
      receive_timeout: 15_000
    )
  end

  defp consume_body(conn), do: consume_body(conn, "")

  defp consume_body(conn, acc) do
    case Plug.Conn.read_body(conn) do
      {:ok, body, conn} -> {:ok, acc <> body, conn}
      {:more, body, conn} -> consume_body(conn, acc <> body)
      {:error, reason} -> {:error, reason}
    end
  end

  defp request_headers(conn) do
    conn.req_headers
    |> Enum.filter(fn {name, _value} -> name in @forward_request_headers end)
    |> then(&[{"x-forwarded-for", conn.remote_ip |> :inet.ntoa() |> to_string()} | &1])
  end

  defp forward_headers(conn, response) do
    Enum.reduce(@forward_response_headers, conn, fn name, conn ->
      case Req.Response.get_header(response, name) do
        [value | _] -> put_resp_header(conn, name, value)
        _ -> conn
      end
    end)
    |> rewrite_location(response)
  end

  defp rewrite_location(conn, response) do
    case Req.Response.get_header(response, "location") do
      ["/" <> path | _] ->
        put_resp_header(conn, "location", "/media/webrtc/" <> path)

      [location | _] ->
        put_resp_header(
          conn,
          "location",
          String.replace(location, "http://127.0.0.1:8889/", "/media/webrtc/")
        )

      _ ->
        conn
    end
  end

  defp safe_parts?(parts), do: Enum.all?(parts, &(&1 =~ ~r/^[A-Za-z0-9_.-]+$/))
end
