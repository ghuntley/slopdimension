defmodule SlopDimensionWeb.ChatLiveTest do
  use SlopDimensionWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias SlopDimension.Chat

  test "feed-only channel shows a read-only state without a composer", %{conn: conn} do
    {:ok, source} = SlopDimension.Feeds.ensure_default_source()
    channel = Chat.get_channel!(source.channel_id)
    {:ok, view, _html} = live(conn, ~p"/channels/#{channel.slug}")
    assert has_element?(view, "#feed-only-state")
    refute has_element?(view, "#message-form")
  end

  test "only a verified user can create and enter a channel", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")
    assert has_element?(view, "#channel-create-link[href='/account']")
    assert {:error, {:redirect, %{to: "/account"}}} = live(conn, ~p"/channels/new")

    user = user_fixture()
    conn = log_in_user(conn, user)
    {:ok, view, _html} = live(conn, ~p"/channels/new")
    assert has_element?(view, "#channel-create-form")

    view
    |> form("#channel-create-form", channel: %{name: "Elixir Garden", topic: "OTP and tea"})
    |> render_submit()

    assert_redirect(view, ~p"/channels/elixir-garden")
  end

  test "rejected chat remains in the composer and never enters the room", %{conn: conn} do
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Rejected Browser Chat"})
    {:ok, view, _html} = live(conn, ~p"/channels/#{channel.slug}")

    view
    |> form("#message-form", message: %{body: "[reject] keep this draft"})
    |> render_submit()

    assert has_element?(view, "#message_body[value='[reject] keep this draft']")
    refute has_element?(view, "#pending-moderation-status")
    assert Chat.recent_messages(channel) == []
  end

  test "provider failure shows only the author a private pending status", %{conn: conn} do
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Queued Browser Chat"})
    {:ok, author, _html} = live(conn, ~p"/channels/#{channel.slug}")
    {:ok, reader, _html} = live(build_conn(), ~p"/channels/#{channel.slug}")

    author
    |> form("#message-form", message: %{body: "[classifier-error] held privately"})
    |> render_submit()

    assert has_element?(author, "#pending-moderation-status")
    refute has_element?(reader, "#pending-moderation-status")
    assert Chat.recent_messages(channel) == []
  end

  test "a later queued approval publishes once to every reader and clears author status", %{
    conn: conn
  } do
    configured = Application.fetch_env!(:slop_dimension, :moderation_classifier)
    on_exit(fn -> Application.put_env(:slop_dimension, :moderation_classifier, configured) end)

    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Queued Approval Chat"})
    {:ok, author, _html} = live(conn, ~p"/channels/#{channel.slug}")
    {:ok, reader, _html} = live(build_conn(), ~p"/channels/#{channel.slug}")

    author
    |> form("#message-form", message: %{body: "[classifier-error] eventually safe"})
    |> render_submit()

    assert has_element?(author, "#pending-moderation-status")

    pending =
      SlopDimension.Repo.get_by!(SlopDimension.Moderation.PendingSubmission,
        channel_id: channel.id
      )

    Application.put_env(
      :slop_dimension,
      :moderation_classifier,
      SlopDimension.Moderation.JidoClassifier
    )

    assert :ok = Chat.resolve_pending_submission(pending.id)
    assert has_element?(author, "#messages", "eventually safe")
    assert has_element?(reader, "#messages", "eventually safe")
    refute has_element?(author, "#pending-moderation-status")
    assert length(Chat.recent_messages(channel)) == 1
  end

  test "television remote wraps through public channels and transfers presence", %{conn: conn} do
    {:ok, alpha} = Chat.create_channel(user_scope(), %{name: "Alpha TV"})
    {:ok, _beta} = Chat.create_channel(user_scope(), %{name: "Beta TV"})

    conn =
      init_test_session(conn, %{
        visitor_id: "tv-viewer",
        nickname: "TV Viewer",
        ip_hash: "known-hash"
      })

    {:ok, view, _html} = live(conn, ~p"/?#{[channel: alpha.slug]}")
    next_channel = Chat.next_public_channel(alpha, :next)

    assert has_element?(view, "#television-home[data-channel-slug='#{alpha.slug}']")
    assert has_element?(view, "#tv-fullscreen-toggle[aria-label='Enter fullscreen']")
    assert has_element?(view, "#tv-chat-button[href='/channels/#{alpha.slug}']")
    assert Map.has_key?(SlopDimensionWeb.Presence.list(Chat.room_topic(alpha)), "tv-viewer")

    view |> element("#channel-up") |> render_click()
    assert_patch(view, ~p"/?#{[channel: next_channel.slug]}")
    assert has_element?(view, "#television-home[data-channel-slug='#{next_channel.slug}']")
    refute Map.has_key?(SlopDimensionWeb.Presence.list(Chat.room_topic(alpha)), "tv-viewer")

    assert Map.has_key?(
             SlopDimensionWeb.Presence.list(Chat.room_topic(next_channel)),
             "tv-viewer"
           )

    view |> element("#channel-down") |> render_click()
    assert_patch(view, ~p"/?#{[channel: alpha.slug]}")
  end

  test "television ignores stale playback metadata from another channel", %{conn: conn} do
    {:ok, selected} = Chat.create_channel(user_scope(), %{name: "Selected TV"})
    {:ok, stale} = Chat.create_channel(user_scope(), %{name: "Stale TV"})
    {:ok, view, _html} = live(conn, ~p"/?#{[channel: selected.slug]}")

    send(view.pid, {
      :playback_snapshot,
      stale.id,
      %{
        now_playing: %{body: "wrong channel"},
        playback_kind: "live"
      }
    })

    refute render(view) =~ "wrong channel"
  end

  test "channel remote switches directly to the adjacent channel", %{conn: conn} do
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Remote Alpha"})
    {:ok, _other} = Chat.create_channel(user_scope(), %{name: "Remote Beta"})
    next_channel = Chat.next_public_channel(channel, :next)
    {:ok, room, _html} = live(conn, ~p"/channels/#{channel.slug}")

    assert has_element?(room, "#channel-surf-remote")
    assert has_element?(room, "#channel-next[href='/channels/#{next_channel.slug}']")

    room |> element("#channel-next") |> render_click()
    assert_redirect(room, ~p"/channels/#{next_channel.slug}")
  end

  test "channel guide contains direct room links and a television fallback", %{conn: conn} do
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Guide Alpha"})

    {:ok, other} =
      Chat.create_channel(user_scope(), %{name: "Guide Beta", topic: "A second frequency"})

    {:ok, room, _html} = live(conn, ~p"/channels/#{channel.slug}")

    assert has_element?(room, "#channel-surf-guide[aria-hidden=true]")
    assert has_element?(room, "#channel-guide-toggle[aria-expanded=false]")
    assert has_element?(room, "#channel-guide-#{other.id}[href='/channels/#{other.slug}']")
    assert has_element?(room, "#open-television[href*='channel=#{channel.slug}']")

    room |> element("#channel-guide-#{other.id}") |> render_click()
    assert_redirect(room, ~p"/channels/#{other.slug}")
  end

  test "archiving the tuned channel automatically selects the next public channel", %{conn: conn} do
    admin = admin_fixture()
    {:ok, first} = Chat.create_channel(user_scope(), %{name: "Archive TV One"})
    {:ok, _second} = Chat.create_channel(user_scope(), %{name: "Archive TV Two"})
    {:ok, view, _html} = live(conn, ~p"/?#{[channel: first.slug]}")

    assert {:ok, _archived} =
             SlopDimension.Moderation.archive_channel(admin, first, "Off air")

    expected = Chat.next_public_channel(first, :next)
    assert_patch(view, ~p"/?#{[channel: expected.slug]}")
    assert has_element?(view, "#television-home[data-channel-slug='#{expected.slug}']")
  end

  test "television renders no signal and keeps channel creation available", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    assert has_element?(view, "#tv-no-signal")
    assert has_element?(view, "#channel-create-link[href='/account']")
    assert has_element?(view, "#channel-up[disabled]")
  end

  test "messages replicate between connected clients in one room", %{conn: conn} do
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Realtime"})
    {:ok, first, _} = live(conn, ~p"/channels/#{channel.slug}")
    {:ok, second, _} = live(build_conn(), ~p"/channels/#{channel.slug}")

    first |> form("#message-form", message: %{body: "hello dimension"}) |> render_submit()

    assert render(first) =~ "hello dimension"
    assert render(second) =~ "hello dimension"
  end

  test "room and home viewers share durable totals and anonymous reaction bursts", %{conn: conn} do
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Reaction broadcast"})

    {:ok, message} =
      Chat.create_message(channel, "author", %{nickname: "Host", body: "audience moment"})

    media = SlopDimension.Media.get_by_message(message.id)
    assert {:ok, _stream} = SlopDimension.Media.mark_playing(channel.id, :live, media, 4_000)

    room_conn =
      init_test_session(conn, %{
        visitor_id: "room-reactor",
        nickname: "Room Reactor",
        ip_hash: "room-hash"
      })

    home_conn =
      build_conn()
      |> init_test_session(%{
        visitor_id: "home-reactor",
        nickname: "Home Reactor",
        ip_hash: "home-hash"
      })

    {:ok, room, _html} = live(room_conn, ~p"/channels/#{channel.slug}")
    {:ok, home, _html} = live(home_conn, ~p"/?#{[channel: channel.slug]}")

    assert has_element?(room, "#channel-like[aria-pressed=false]", "0")
    assert has_element?(home, "#home-like[aria-pressed=false]", "0")

    render_hook(room, "react", %{
      "media_id" => media.id,
      "reaction" => "like",
      "pulses" => 3
    })

    assert_push_event(room, "media_reaction_burst", %{
      media_id: media_id,
      reaction: "like",
      pulses: 3
    })

    assert media_id == media.id

    assert_push_event(home, "media_reaction_burst", %{
      media_id: ^media_id,
      reaction: "like",
      pulses: 3
    })

    assert has_element?(room, "#channel-like[aria-pressed=true]", "1")
    assert has_element?(home, "#home-like[aria-pressed=false]", "1")

    render_hook(room, "react", %{
      "media_id" => media.id,
      "reaction" => "like",
      "pulses" => 2
    })

    assert SlopDimension.Media.reaction_counts(media.id) == %{like: 1, dislike: 0}
  end

  test "reaction events from stale media and another channel are ignored", %{conn: conn} do
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Reaction isolation"})
    {:ok, other} = Chat.create_channel(user_scope(), %{name: "Reaction isolation other"})
    {:ok, message} = Chat.create_message(channel, "author", %{nickname: "Host", body: "current"})

    {:ok, other_message} =
      Chat.create_message(other, "author", %{nickname: "Host", body: "other"})

    media = SlopDimension.Media.get_by_message(message.id)
    other_media = SlopDimension.Media.get_by_message(other_message.id)
    assert {:ok, _stream} = SlopDimension.Media.mark_playing(channel.id, :live, media, 4_000)
    assert {:ok, _stream} = SlopDimension.Media.mark_playing(other.id, :live, other_media, 4_000)
    {:ok, room, _html} = live(conn, ~p"/channels/#{channel.slug}")

    send(room.pid, {:media_reaction_burst, other.id, other_media.id, "like", 4})
    refute_push_event(room, "media_reaction_burst", _payload, 50)

    send(room.pid, {:media_reaction_burst, channel.id, other_media.id, "like", 4})
    refute_push_event(room, "media_reaction_burst", _payload, 50)
    assert has_element?(room, "#channel-like", "0")
  end

  test "the same anonymous identity stays synchronized across sessions", %{conn: conn} do
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Reaction identity sync"})
    {:ok, message} = Chat.create_message(channel, "author", %{nickname: "Host", body: "sync"})
    media = SlopDimension.Media.get_by_message(message.id)
    assert {:ok, _stream} = SlopDimension.Media.mark_playing(channel.id, :live, media, 4_000)

    session = %{
      visitor_id: "shared-reactor",
      nickname: "Shared Reactor",
      ip_hash: "shared-hash"
    }

    {:ok, first, _html} = live(init_test_session(conn, session), ~p"/channels/#{channel.slug}")

    {:ok, second, _html} =
      live(init_test_session(build_conn(), session), ~p"/channels/#{channel.slug}")

    render_hook(first, "react", %{
      "media_id" => media.id,
      "reaction" => "dislike",
      "pulses" => 1
    })

    assert has_element?(first, "#channel-dislike[aria-pressed=true]", "1")
    assert has_element?(second, "#channel-dislike[aria-pressed=true]", "1")
  end

  test "a banned anonymous visitor cannot vote or publish bursts", %{conn: conn} do
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Banned reactions"})
    {:ok, message} = Chat.create_message(channel, "author", %{nickname: "Host", body: "blocked"})
    media = SlopDimension.Media.get_by_message(message.id)
    assert {:ok, _stream} = SlopDimension.Media.mark_playing(channel.id, :live, media, 4_000)
    admin = admin_fixture()

    assert {:ok, _ban} =
             SlopDimension.Moderation.ban_visitor(admin, %{
               "visitor_id" => "banned-reactor",
               "reason" => "Reaction abuse"
             })

    banned_conn =
      init_test_session(conn, %{
        visitor_id: "banned-reactor",
        nickname: "Banned Reactor",
        ip_hash: nil
      })

    {:ok, room, _html} = live(banned_conn, ~p"/channels/#{channel.slug}")

    render_hook(room, "react", %{
      "media_id" => media.id,
      "reaction" => "like",
      "pulses" => 4
    })

    refute_push_event(room, "media_reaction_burst", _payload, 50)
    assert SlopDimension.Media.reaction_counts(media.id) == %{like: 0, dislike: 0}
  end

  test "reaction controls stay rendered while playback changes", %{conn: conn} do
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Stable reaction controls"})

    {:ok, first_message} =
      Chat.create_message(channel, "author", %{nickname: "Host", body: "first clip"})

    {:ok, second_message} =
      Chat.create_message(channel, "author", %{nickname: "Host", body: "second clip"})

    first_media = SlopDimension.Media.get_by_message(first_message.id)
    second_media = SlopDimension.Media.get_by_message(second_message.id)

    assert {:ok, _stream} =
             SlopDimension.Media.mark_playing(channel.id, :live, first_media, 4_000)

    {:ok, room, _html} = live(conn, ~p"/channels/#{channel.slug}")

    assert has_element?(room, "#channel-reaction-controls[data-media-id='#{first_media.id}']")
    refute has_element?(room, "#channel-like[disabled]")

    assert {:ok, _stream} = SlopDimension.Media.clear_playback(channel.id)
    assert has_element?(room, "#channel-reaction-controls")
    assert has_element?(room, "#channel-like[disabled]")

    assert {:ok, _stream} =
             SlopDimension.Media.mark_playing(channel.id, :history, second_media, 4_000)

    assert has_element?(room, "#channel-reaction-controls[data-media-id='#{second_media.id}']")
    refute has_element?(room, "#channel-like[disabled]")
  end

  test "directory stays connected when a room publishes a message", %{conn: conn} do
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Directory Presence"})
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

    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Media Browser"})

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
    assert has_element?(view, "#channel-media-player[data-fullscreen-target='#channel-media']")

    assert has_element?(
             view,
             "#channel-media-player iframe[data-transport=webrtc][src*='controls=false']"
           )

    assert has_element?(
             view,
             "#channel-media-player iframe[data-transport=hls][src*='controls=false']"
           )

    assert has_element?(view, "#channel-stage")
    assert has_element?(view, "#channel-stage[phx-hook=ChannelIntro]")
    assert has_element?(view, "#channel-intro[data-intro-visible=true]")
    assert has_element?(view, "#player-fullscreen-toggle[aria-label='Enter fullscreen']")
    assert has_element?(view, "#chat-tab[aria-selected=true]")
    assert has_element?(view, "#queue-tab")
  end

  test "playback queue and current item replicate to every reader and hydrate late joins", %{
    conn: conn
  } do
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Shared Broadcast"})
    {:ok, first, _} = live(conn, ~p"/channels/#{channel.slug}")
    {:ok, second, _} = live(build_conn(), ~p"/channels/#{channel.slug}")

    first |> form("#message-form", message: %{body: "next on air"}) |> render_submit()

    assert has_element?(first, "#queue-tab", "1")
    assert has_element?(second, "#queue-tab", "1")

    message = List.last(Chat.recent_messages(channel))
    media = SlopDimension.Media.get_by_message(message.id)
    assert {:ok, _stream} = SlopDimension.Media.mark_playing(channel.id, :live, media, 4_000)

    assert has_element?(first, "#now-playing-card", "next on air")
    assert has_element?(second, "#now-playing-card", "next on air")
    assert has_element?(first, "#queue-tab", "0")

    {:ok, late, _} = live(build_conn(), ~p"/channels/#{channel.slug}")
    assert has_element?(late, "#now-playing-card", "next on air")
  end

  test "messages never leak into a different room", %{conn: conn} do
    {:ok, first_channel} = Chat.create_channel(user_scope(), %{name: "First"})
    {:ok, second_channel} = Chat.create_channel(user_scope(), %{name: "Second"})
    {:ok, first, _} = live(conn, ~p"/channels/#{first_channel.slug}")
    {:ok, second, _} = live(build_conn(), ~p"/channels/#{second_channel.slug}")

    first |> form("#message-form", message: %{body: "room secret"}) |> render_submit()
    assert render(first) =~ "room secret"
    refute render(second) =~ "room secret"
  end

  test "moderation tombstones and archive state replicate immediately", %{conn: conn} do
    admin = admin_fixture()
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Moderated Live"})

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
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Archived"})
    assert {:ok, _} = SlopDimension.Moderation.archive_channel(admin, channel, "Closed")

    assert {:error, {:live_redirect, %{to: "/"}}} = live(conn, ~p"/channels/#{channel.slug}")
  end

  test "a repeated persisted broadcast does not duplicate a streamed message", %{conn: conn} do
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Idempotent"})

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
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Banned Room"})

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
