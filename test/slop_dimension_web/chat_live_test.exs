defmodule SlopDimensionWeb.ChatLiveTest do
  use SlopDimensionWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias SlopDimension.Chat

  test "visitor can create and enter a channel", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")
    assert has_element?(view, "#channel-create-form")

    view
    |> form("#channel-create-form", channel: %{name: "Elixir Garden", topic: "OTP and tea"})
    |> render_submit()

    assert_redirect(view, ~p"/channels/elixir-garden")
  end

  test "messages replicate between connected clients in one room", %{conn: conn} do
    {:ok, channel} = Chat.create_channel(%{name: "Realtime"})
    {:ok, first, _} = live(conn, ~p"/channels/#{channel.slug}")
    {:ok, second, _} = live(build_conn(), ~p"/channels/#{channel.slug}")

    first |> form("#message-form", message: %{body: "hello dimension"}) |> render_submit()

    assert render(first) =~ "hello dimension"
    assert render(second) =~ "hello dimension"
  end

  test "directory stays connected when a room publishes a message", %{conn: conn} do
    {:ok, channel} = Chat.create_channel(%{name: "Directory Presence"})
    {:ok, directory, _html} = live(conn, ~p"/")

    {:ok, message} =
      Chat.create_message(channel, "visitor", %{nickname: "Guest", body: "room activity"})

    Chat.broadcast_message(message)

    assert has_element?(directory, "#channels-#{channel.id}")
  end

  test "anonymous composer and media player render usable browser targets", %{conn: conn} do
    original_media_enabled = Application.get_env(:slop_dimension, :media_enabled)
    Application.put_env(:slop_dimension, :media_enabled, true)

    on_exit(fn ->
      Application.put_env(:slop_dimension, :media_enabled, original_media_enabled)
    end)

    {:ok, channel} = Chat.create_channel(%{name: "Media Browser"})

    conn =
      init_test_session(conn, %{
        visitor_id: "known-guest",
        nickname: "Known Guest",
        ip_hash: "known-hash"
      })

    {:ok, view, _html} = live(conn, ~p"/channels/#{channel.slug}")

    assert has_element?(view, "#message-form")
    assert has_element?(view, "#message_body")
    assert has_element?(view, "label[for=message_body]", "Message as Known Guest")
    assert has_element?(view, "#channel-media-player[src$='/']")
  end

  test "messages never leak into a different room", %{conn: conn} do
    {:ok, first_channel} = Chat.create_channel(%{name: "First"})
    {:ok, second_channel} = Chat.create_channel(%{name: "Second"})
    {:ok, first, _} = live(conn, ~p"/channels/#{first_channel.slug}")
    {:ok, second, _} = live(build_conn(), ~p"/channels/#{second_channel.slug}")

    first |> form("#message-form", message: %{body: "room secret"}) |> render_submit()
    assert render(first) =~ "room secret"
    refute render(second) =~ "room secret"
  end

  test "moderation tombstones and archive state replicate immediately", %{conn: conn} do
    admin = admin_fixture()
    {:ok, channel} = Chat.create_channel(%{name: "Moderated Live"})

    {:ok, message} =
      Chat.create_message(channel, "visitor", %{nickname: "Guest", body: "sensitive text"})

    {:ok, view, _} = live(conn, ~p"/channels/#{channel.slug}")

    assert render(view) =~ "sensitive text"
    assert {:ok, _} = SlopDimension.Moderation.delete_message(admin, message, "Rule violation")
    html = render(view)
    assert html =~ "Message removed by a moderator"
    refute html =~ "sensitive text"

    assert {:ok, _} =
             SlopDimension.Moderation.archive_channel(admin, channel, "Conversation ended")

    assert render(view) =~ "Channel archived"
    refute has_element?(view, "#message-form")
  end

  test "archived channels reject fresh public joins", %{conn: conn} do
    admin = admin_fixture()
    {:ok, channel} = Chat.create_channel(%{name: "Archived"})
    assert {:ok, _} = SlopDimension.Moderation.archive_channel(admin, channel, "Closed")

    assert {:error, {:live_redirect, %{to: "/"}}} = live(conn, ~p"/channels/#{channel.slug}")
  end

  test "a repeated persisted broadcast does not duplicate a streamed message", %{conn: conn} do
    {:ok, channel} = Chat.create_channel(%{name: "Idempotent"})

    {:ok, message} =
      Chat.create_message(channel, "visitor", %{nickname: "Guest", body: "once only"})

    {:ok, view, _} = live(conn, ~p"/channels/#{channel.slug}")

    Chat.broadcast_message(message)
    Chat.broadcast_message(message)

    assert has_element?(view, "#messages-#{message.id}", "once only")

    count =
      render(view)
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#messages-#{message.id}")
      |> Enum.count()

    assert count == 1
  end

  test "an active ban disables posting on connect", %{conn: conn} do
    admin = admin_fixture()
    visitor_id = "known-visitor"
    {:ok, channel} = Chat.create_channel(%{name: "Banned Room"})

    assert {:ok, _ban} =
             SlopDimension.Moderation.ban_visitor(admin, %{
               "visitor_id" => visitor_id,
               "reason" => "Spam"
             })

    conn =
      init_test_session(conn, %{visitor_id: visitor_id, nickname: "Known", ip_hash: "known-hash"})

    {:ok, view, _} = live(conn, ~p"/channels/#{channel.slug}")
    assert has_element?(view, "#banned-state")
    refute has_element?(view, "#message-form")
  end
end
