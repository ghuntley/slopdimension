defmodule SlopDimensionWeb.MediaArchiveControllerTest do
  use SlopDimensionWeb.ConnCase, async: false

  alias SlopDimension.{Chat, Media}
  alias SlopDimension.Media.{MessageMedia, Storage}

  setup %{conn: conn} do
    File.mkdir_p!(Storage.root())
    admin = admin_fixture()
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Archive access"})
    {:ok, message} = Chat.create_message(channel, "visitor", %{nickname: "Guest", body: "clip"})
    relative = Storage.relative_path(channel.id, message.id, message.body)
    {:ok, path} = Storage.absolute_path(relative)
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, "0123456789")

    media =
      Media.get_by_message(message.id)
      |> MessageMedia.changeset(%{state: "ready", relative_path: relative})
      |> SlopDimension.Repo.update!()

    on_exit(fn -> File.rm(path) end)
    %{conn: conn, admin: admin, media: media}
  end

  test "archive requires an authenticated administrator", %{conn: conn, media: media} do
    conn = get(conn, ~p"/admin/media/#{media.id}")
    assert redirected_to(conn) == ~p"/admin/login"
  end

  test "admin can request a bounded byte range", %{conn: conn, admin: admin, media: media} do
    conn = conn |> log_in_admin(admin) |> put_req_header("range", "bytes=2-5")
    conn = get(conn, ~p"/admin/media/#{media.id}")

    assert conn.status == 206
    assert response(conn, 206) == "2345"
    assert get_resp_header(conn, "content-range") == ["bytes 2-5/10"]
  end

  test "malformed ranges return 416 rather than raising", %{
    conn: conn,
    admin: admin,
    media: media
  } do
    conn = conn |> log_in_admin(admin) |> put_req_header("range", "bytes=nope")
    conn = get(conn, ~p"/admin/media/#{media.id}")
    assert response(conn, 416) == ""
  end
end
