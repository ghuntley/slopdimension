defmodule SlopDimensionWeb.AdminFlowTest do
  use SlopDimensionWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  test "anonymous visitors are redirected from the control room", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/admin/login"}}} = live(conn, ~p"/admin")
  end

  test "admin can log in and open the control room", %{conn: conn} do
    admin = admin_fixture(%{"password" => "control room password"})

    conn =
      post(conn, ~p"/admin/login", %{
        "admin" => %{"email" => admin.email, "password" => "control room password"}
      })

    assert redirected_to(conn) == ~p"/admin"
    conn = recycle(conn)
    {:ok, view, html} = live(conn, ~p"/admin")
    assert html =~ "Control room"
    assert has_element?(view, "#admin-dashboard")
  end

  test "admin media page shows archive and feed operations", %{conn: conn} do
    admin = admin_fixture()
    {:ok, channel} = SlopDimension.Chat.create_channel(user_scope(), %{name: "Media operations"})

    {:ok, message} =
      SlopDimension.Chat.create_message(channel, "visitor", %{
        nickname: "Guest",
        body: "operations"
      })

    SlopDimension.Media.get_by_message(message.id)
    |> SlopDimension.Media.MessageMedia.changeset(%{state: "failed", last_error: "test failure"})
    |> SlopDimension.Repo.update!()

    {:ok, view, html} = live(log_in_admin(conn, admin), ~p"/admin/media")
    assert html =~ "Ready clips"
    assert has_element?(view, "#admin-media")
    assert has_element?(view, "button[phx-click='retry-media']")
  end
end
