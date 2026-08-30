defmodule SlopDimensionWeb.UserAuthTest do
  use SlopDimensionWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Ecto.Query

  alias SlopDimension.Accounts
  alias SlopDimension.Accounts.UserToken
  alias SlopDimension.Chat
  alias SlopDimension.Media.MediaReaction
  alias SlopDimension.Moderation
  alias SlopDimension.Repo

  setup do
    Application.put_env(:slop_dimension, :user_notifier_test_pid, self())
    on_exit(fn -> Application.delete_env(:slop_dimension, :user_notifier_test_pid) end)
    :ok
  end

  test "magic link claims the consuming browser and permits owned channel creation", %{conn: conn} do
    conn = get(conn, ~p"/account")
    assert html_response(conn, 200) =~ "Claim your signal"

    conn = post(conn, ~p"/account", account: %{email: "Viewer@Example.COM"})
    assert redirected_to(conn) == ~p"/account"
    assert_receive {:magic_link, "viewer@example.com", url}
    token = url |> URI.parse() |> Map.fetch!(:path) |> Path.basename()

    conn = recycle(conn) |> get(~p"/account/magic/#{token}")
    assert redirected_to(conn) == ~p"/"
    user = Accounts.get_user_by_email("viewer@example.com")
    assert user.confirmed_at
    assert get_session(conn, :visitor_id) == user.visitor_id

    conn = recycle(conn)
    {:ok, view, _html} = live(conn, ~p"/channels/new")

    view
    |> form("#channel-create-form", channel: %{name: "Account Television", topic: "Verified"})
    |> render_submit()

    assert_redirect(view, ~p"/channels/account-television")
    assert Chat.get_channel_by_slug("account-television").created_by_user_id == user.id
  end

  test "repeat login merges messages and keeps the most recent reaction", %{conn: conn} do
    user = user_fixture()
    channel = Chat.create_channel(Accounts.Scope.for_user(user), %{name: "Merge TV"}) |> elem(1)
    source = "anonymous-source"

    {:ok, message} = Chat.create_message(channel, source, %{nickname: "Before", body: "merge me"})
    media = SlopDimension.Media.get_by_message(message.id)

    target_vote =
      Repo.insert!(%MediaReaction{
        message_media_id: media.id,
        visitor_id: user.visitor_id,
        kind: "like"
      })

    source_vote =
      Repo.insert!(%MediaReaction{
        message_media_id: media.id,
        visitor_id: source,
        kind: "dislike"
      })

    source_vote
    |> Ecto.Changeset.change(updated_at: DateTime.add(target_vote.updated_at, 1, :second))
    |> Repo.update!()

    :ok = Accounts.request_magic_link(user.email, &"http://example.test/account/magic/#{&1}")
    assert_receive {:magic_link, _email, url}
    token = url |> URI.parse() |> Map.fetch!(:path) |> Path.basename()

    conn = init_test_session(conn, %{visitor_id: source, nickname: "Before", ip_hash: nil})
    conn = get(conn, ~p"/account/magic/#{token}")
    assert redirected_to(conn) == ~p"/"

    assert Repo.get!(SlopDimension.Chat.Message, message.id).visitor_id == user.visitor_id

    assert Repo.get_by!(MediaReaction, message_media_id: media.id, visitor_id: user.visitor_id).kind ==
             "dislike"

    assert Repo.aggregate(MediaReaction, :count) == 1
    assert Accounts.canonical_visitor_id(source) == user.visitor_id
  end

  test "context rejects anonymous channel creation" do
    assert {:error, :unauthorized} =
             Chat.create_channel(%Accounts.Scope{}, %{name: "Unauthorized"})
  end

  test "magic links are single-use" do
    :ok =
      Accounts.request_magic_link("once@example.com", &"http://example.test/account/magic/#{&1}")

    assert_receive {:magic_link, _email, url}
    token = url |> URI.parse() |> Map.fetch!(:path) |> Path.basename()
    visitor = %{id: random_visitor_id(), nickname: "OnceViewer", ip_hash: nil}

    assert {:ok, _user} = Accounts.consume_magic_link(token, visitor)
    assert {:error, :invalid_or_expired} = Accounts.consume_magic_link(token, visitor)
  end

  test "expired magic links and sessions are rejected" do
    :ok =
      Accounts.request_magic_link(
        "expired@example.com",
        &"http://example.test/account/magic/#{&1}"
      )

    assert_receive {:magic_link, _email, url}
    token = url |> URI.parse() |> Map.fetch!(:path) |> Path.basename()

    Repo.update_all(from(t in UserToken, where: t.context == "magic"),
      set: [inserted_at: DateTime.add(DateTime.utc_now(:second), -16, :minute)]
    )

    visitor = %{id: random_visitor_id(), nickname: "ExpiredViewer", ip_hash: nil}
    assert {:error, :invalid_or_expired} = Accounts.consume_magic_link(token, visitor)

    user = user_fixture()
    session_token = Accounts.generate_user_session_token(user)

    Repo.update_all(from(t in UserToken, where: t.context == "session"),
      set: [inserted_at: DateTime.add(DateTime.utc_now(:second), -15, :day)]
    )

    refute Accounts.get_user_by_session_token(session_token)
  end

  test "invalid email returns the same entry route without creating an account", %{conn: conn} do
    conn = post(conn, ~p"/account", account: %{email: "not-an-email"})
    assert redirected_to(conn) == ~p"/account"
    refute Accounts.get_user_by_email("not-an-email")
  end

  test "an active source ban follows the canonical account after merge" do
    user = user_fixture()
    source = "banned-anonymous-source"
    admin = admin_fixture()

    assert {:ok, _ban} =
             Moderation.ban_visitor(admin, %{
               "visitor_id" => source,
               "reason" => "Merge must not evade this"
             })

    :ok = Accounts.request_magic_link(user.email, &"http://example.test/account/magic/#{&1}")
    assert_receive {:magic_link, _email, url}
    token = url |> URI.parse() |> Map.fetch!(:path) |> Path.basename()

    assert {:ok, _user} =
             Accounts.consume_magic_link(token, %{id: source, nickname: "Banned", ip_hash: nil})

    assert %SlopDimension.Moderation.Ban{} = Moderation.active_ban(user.visitor_id)
  end

  test "admin login establishes both roles and logout removes both while keeping continuity", %{
    conn: conn
  } do
    admin = admin_fixture(%{"password" => "control room password"})
    source = random_visitor_id()
    conn = init_test_session(conn, %{visitor_id: source, nickname: "AdminBefore"})

    conn =
      post(conn, ~p"/admin/login", %{
        "admin" => %{"email" => admin.email, "password" => "control room password"}
      })

    assert get_session(conn, :admin_token)
    assert get_session(conn, :user_token)
    visitor_id = get_session(conn, :visitor_id)
    assert is_binary(visitor_id)
    assert Accounts.canonical_visitor_id(source) == visitor_id

    conn = conn |> recycle() |> delete(~p"/admin/logout")
    refute get_session(conn, :admin_token)
    refute get_session(conn, :user_token)
    assert get_session(conn, :visitor_id) == visitor_id
  end

  defp random_visitor_id,
    do: :crypto.strong_rand_bytes(18) |> Base.url_encode64(padding: false)
end
