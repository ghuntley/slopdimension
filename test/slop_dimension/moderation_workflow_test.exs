defmodule SlopDimension.ModerationWorkflowTest do
  use SlopDimension.DataCase, async: false
  use Oban.Testing, repo: SlopDimension.Repo

  alias SlopDimension.{Chat, Media, Moderation}
  alias SlopDimension.Media.{EncodeWorker, MessageMedia}

  test "admins can edit and archive channels with audit records" do
    admin = SlopDimensionWeb.ConnCase.admin_fixture()
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Before", topic: "old"})

    assert {:ok, updated} =
             Moderation.update_channel(
               admin,
               channel,
               %{name: "After", topic: "new"},
               "Clarify topic"
             )

    assert updated.name == "After"
    assert {:ok, archived} = Moderation.archive_channel(admin, updated, "Dormant")
    assert archived.archived_at
    assert {:ok, restored} = Moderation.restore_channel(admin, archived, "Reopened")
    refute restored.archived_at

    assert Enum.map(Moderation.list_audit_events(), & &1.action) == [
             "channel.restored",
             "channel.archived",
             "channel.updated"
           ]
  end

  test "temporary bans can become permanent and be filtered in audit" do
    admin = SlopDimensionWeb.ConnCase.admin_fixture()

    assert {:ok, ban} =
             Moderation.ban_visitor(admin, %{"visitor_id" => "visitor-1", "reason" => "Spam"})

    assert ban.expires_at

    assert {:ok, permanent} =
             Moderation.update_ban(admin, ban, %{"expires_at" => nil}, "Escalated")

    assert is_nil(permanent.expires_at)
    assert [_event] = Moderation.list_audit_events(100, "updated")
  end

  test "disabled administrators are rejected at the context boundary" do
    actor = SlopDimensionWeb.ConnCase.admin_fixture()
    target = SlopDimensionWeb.ConnCase.admin_fixture()
    assert {:ok, disabled} = SlopDimension.Accounts.set_admin_enabled(actor, target, false)

    assert {:error, :unauthorized} =
             Moderation.ban_visitor(disabled, %{"visitor_id" => "v", "reason" => "No authority"})
  end

  test "message deletion hides media in the same audited workflow" do
    admin = SlopDimensionWeb.ConnCase.admin_fixture()
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Media moderation"})
    {:ok, message} = Chat.create_message(channel, "visitor", %{nickname: "Guest", body: "remove"})

    assert {:ok, _message} = Moderation.delete_message(admin, message, "Unsafe")
    assert Media.get_by_message(message.id).state == "hidden"
    assert [%{action: "message.deleted"}] = Moderation.list_audit_events()
  end

  test "media retry is authorized, transactional, and audited" do
    admin = SlopDimensionWeb.ConnCase.admin_fixture()
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Retry media"})
    {:ok, message} = Chat.create_message(channel, "visitor", %{nickname: "Guest", body: "retry"})

    failed =
      Media.get_by_message(message.id)
      |> MessageMedia.changeset(%{state: "failed", last_error: "encoder unavailable"})
      |> SlopDimension.Repo.update!()

    assert {:ok, pending} = Moderation.retry_media(admin, failed)
    assert pending.state == "pending"
    assert_enqueued(worker: EncodeWorker, args: %{message_id: message.id})
    assert [%{action: "media.retried"}] = Moderation.list_audit_events()
  end
end
