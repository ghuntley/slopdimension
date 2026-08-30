defmodule SlopDimensionWeb.ModerationAdminTest do
  use SlopDimensionWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias SlopDimension.Chat

  setup :register_and_log_in_admin

  test "authenticated administrators can inspect sanitized classifier operations", %{conn: conn} do
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Admin classifier status"})

    assert {:error, {:moderated, "profanity_or_mature"}} =
             Chat.create_message(channel, "private-admin-test-visitor", %{
               nickname: "Guest",
               body: "[reject] never render this rejected body"
             })

    {:ok, view, _html} = live(conn, ~p"/admin/moderation")

    assert has_element?(view, "#admin-moderation")
    assert has_element?(view, "#moderation-category-counts")
    assert has_element?(view, "[id^=moderation-decision-]")
    refute has_element?(view, "#admin-moderation", "never render this rejected body")
    refute has_element?(view, "#admin-moderation", "private-admin-test-visitor")
  end

  test "moderation operations route requires an authenticated admin" do
    assert {:error, {:redirect, %{to: "/admin/login"}}} =
             live(build_conn(), ~p"/admin/moderation")
  end
end
