defmodule SlopDimensionWeb.MediaArchiveController do
  use SlopDimensionWeb, :controller

  alias SlopDimension.Media

  def show(conn, %{"id" => id}) do
    with {id, ""} <- Integer.parse(id),
         media when not is_nil(media) <- Media.get_media(id),
         {:ok, path} <- Media.archive_path(media),
         true <- File.regular?(path) do
      send_video(conn, path)
    else
      _ -> send_resp(conn, 404, "Archive not found")
    end
  end

  defp send_video(conn, path) do
    size = File.stat!(path).size

    case get_req_header(conn, "range") do
      ["bytes=" <> range] ->
        send_range(conn, path, size, range)

      _ ->
        conn
        |> put_resp_content_type("video/mp4")
        |> put_resp_header("accept-ranges", "bytes")
        |> send_file(200, path)
    end
  end

  defp send_range(conn, path, size, range) do
    with {:ok, start, finish} <- parse_range(range, size) do
      length = finish - start + 1

      conn
      |> put_resp_content_type("video/mp4")
      |> put_resp_header("accept-ranges", "bytes")
      |> put_resp_header("content-range", "bytes #{start}-#{finish}/#{size}")
      |> send_file(206, path, start, length)
    else
      _ -> conn |> put_resp_header("content-range", "bytes */#{size}") |> send_resp(416, "")
    end
  end

  defp parse_range(range, size) do
    case String.split(range, "-", parts: 2) do
      ["", suffix] ->
        with {count, ""} <- Integer.parse(suffix),
             true <- count > 0 do
          {:ok, max(size - count, 0), size - 1}
        else
          _ -> :error
        end

      [first, last] ->
        with {start, ""} <- Integer.parse(first),
             true <- start >= 0 and start < size,
             {:ok, finish} <- parse_finish(last, size),
             true <- finish >= start do
          {:ok, start, finish}
        else
          _ -> :error
        end

      _ ->
        :error
    end
  end

  defp parse_finish("", size), do: {:ok, size - 1}

  defp parse_finish(value, size) do
    case Integer.parse(value) do
      {finish, ""} when finish >= 0 -> {:ok, min(finish, size - 1)}
      _ -> :error
    end
  end
end
