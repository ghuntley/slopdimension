defmodule SlopDimensionWeb.ModerationAdminTest do
  use SlopDimensionWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias SlopDimension.Chat

  setup :register_and_log_in_admin

  setup do
    previous_oauth = Application.get_env(:slop_dimension, :inference_oauth_client)

    Application.put_env(
      :slop_dimension,
      :inference_oauth_client,
      SlopDimension.TestInferenceOAuth
    )

    Application.put_env(:slop_dimension, :test_inference_pid, self())

    on_exit(fn ->
      if previous_oauth,
        do: Application.put_env(:slop_dimension, :inference_oauth_client, previous_oauth),
        else: Application.delete_env(:slop_dimension, :inference_oauth_client)

      Application.delete_env(:slop_dimension, :test_inference_pid)
    end)

    :ok
  end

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

  test "administrators can start and cancel a Codex device login", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/admin/moderation")

    assert has_element?(view, "#inference-configuration")
    assert has_element?(view, "#inference-connect-form")

    view
    |> form("#inference-connect-form", inference: %{model: "gpt-5.6-luna"})
    |> render_submit()

    assert has_element?(view, "#codex-device-login")
    assert has_element?(view, "#codex-device-code", "ABCD-EFGH")
    assert has_element?(view, "#codex-device-verification-link")
    refute render(view) =~ "test-device-auth-id"

    view |> element("#cancel-inference-login") |> render_click()

    refute has_element?(view, "#codex-device-login")
    assert has_element?(view, "#inference-connect-form")
  end
end
