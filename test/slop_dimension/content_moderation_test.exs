defmodule SlopDimension.ContentModerationTest do
  use SlopDimension.DataCase, async: false
  use Oban.Testing, repo: SlopDimension.Repo

  alias SlopDimension.Chat
  alias SlopDimension.Media.{EncodeWorker, MessageMedia}
  alias SlopDimension.Moderation
  alias SlopDimension.Moderation.{ContentModerationDecision, EncryptedSubmission}
  alias SlopDimension.Moderation.{JidoClassifier, PendingSubmission, PendingSubmissionWorker}

  setup do
    configured = Application.fetch_env!(:slop_dimension, :moderation_classifier)
    on_exit(fn -> Application.put_env(:slop_dimension, :moderation_classifier, configured) end)
    :ok
  end

  test "approved content atomically creates the message, media, job, and sanitized decision" do
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Moderated allow"})

    assert {:ok, message} =
             Chat.create_message(channel, "private-visitor", "private-ip-hash", %{
               nickname: "Guest",
               body: "a family safe message"
             })

    assert %MessageMedia{message_id: message_id} =
             Repo.get_by(MessageMedia, message_id: message.id)

    assert message_id == message.id
    assert_enqueued(worker: EncodeWorker, args: %{message_id: message.id})

    decision = Repo.get_by!(ContentModerationDecision, message_id: message.id)
    assert decision.outcome == "allowed"
    assert decision.category == "safe"
    assert decision.source == "synchronous"
    refute inspect(decision) =~ "a family safe message"
    refute inspect(decision) =~ "private-visitor"
    refute inspect(decision) =~ "private-ip-hash"
  end

  test "rejected content stores metadata only and creates no public or media records" do
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Moderated reject"})
    body = "[reject] secret rejected content"
    Repo.delete_all(Oban.Job)

    assert {:error, {:moderated, "profanity_or_mature"}} =
             Chat.create_message(channel, "private-visitor", %{nickname: "Guest", body: body})

    assert Repo.aggregate(
             from(m in SlopDimension.Chat.Message, where: m.channel_id == ^channel.id),
             :count
           ) == 0

    assert Repo.aggregate(from(m in MessageMedia, where: m.channel_id == ^channel.id), :count) ==
             0

    refute_enqueued(worker: EncodeWorker)

    decision = Repo.one!(ContentModerationDecision)
    assert decision.outcome == "rejected"
    assert decision.category == "profanity_or_mature"
    refute inspect(decision) =~ body
    refute inspect(decision) =~ "private-visitor"
  end

  test "provider failure queues authenticated ciphertext and later approval publishes once" do
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Moderated queue"})
    body = "[classifier-error] delayed but safe"

    assert {:ok, {:queued, pending}} =
             Chat.create_message(channel, "queued-visitor", "queued-ip-hash", %{
               nickname: "Queued Guest",
               body: body
             })

    assert Repo.aggregate(
             from(m in SlopDimension.Chat.Message, where: m.channel_id == ^channel.id),
             :count
           ) == 0

    assert Repo.aggregate(from(m in MessageMedia, where: m.channel_id == ^channel.id), :count) ==
             0

    assert pending.expires_at == DateTime.add(pending.inserted_at, 15, :minute)
    refute pending.ciphertext =~ body
    refute pending.ciphertext =~ "queued-visitor"

    assert {:ok, payload} = EncryptedSubmission.decrypt(pending)
    assert payload["body"] == body
    assert payload["visitor_id"] == "queued-visitor"
    assert_enqueued(worker: PendingSubmissionWorker, args: %{pending_submission_id: pending.id})

    Application.put_env(:slop_dimension, :moderation_classifier, JidoClassifier)
    assert :ok = Chat.resolve_pending_submission(pending.id)
    assert :ok = Chat.resolve_pending_submission(pending.id)

    assert Repo.aggregate(
             from(p in PendingSubmission, where: p.channel_id == ^channel.id),
             :count
           ) == 0

    assert Repo.aggregate(
             from(m in SlopDimension.Chat.Message, where: m.channel_id == ^channel.id),
             :count
           ) == 1

    assert Repo.aggregate(from(m in MessageMedia, where: m.channel_id == ^channel.id), :count) ==
             1

    assert Repo.aggregate(
             from(d in ContentModerationDecision, where: d.channel_id == ^channel.id),
             :count
           ) == 1

    assert Repo.one!(from(d in ContentModerationDecision, where: d.channel_id == ^channel.id)).source ==
             "queued"
  end

  test "ciphertext rejects tampering" do
    encrypted = EncryptedSubmission.encrypt(%{"body" => "private"})
    tampered = %{encrypted | ciphertext: encrypted.ciphertext <> <<0>>}
    assert {:error, :invalid_ciphertext} = EncryptedSubmission.decrypt(tampered)
  end

  test "Jido classifier uses a pooled agent and keeps content out of returned decision" do
    assert {:ok, decision} = JidoClassifier.classify("Guest", "safe via jido", timeout: 1_000)
    assert decision.outcome == :allowed
    refute inspect(decision) =~ "safe via jido"

    assert {:ok, rejected} =
             JidoClassifier.classify("Guest", "[llm-reject] scam", timeout: 1_000)

    assert rejected.outcome == :rejected
    assert rejected.category == "spam_or_scam"
  end

  test "operations expose pool and queue metadata without pending plaintext" do
    operations = Moderation.moderation_operations()
    assert is_map(operations.pool)
    assert operations.pending_count == 0
    assert operations.decisions == %{}
  end

  test "expired pending content is deleted without becoming a message" do
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Moderated expiry"})

    assert {:ok, {:queued, pending}} =
             Chat.create_message(channel, "expiry-visitor", %{
               nickname: "Guest",
               body: "[classifier-error] expires privately"
             })

    assert :ok = Chat.resolve_pending_submission(pending.id, pending.expires_at)
    refute Repo.get(PendingSubmission, pending.id)

    assert Repo.aggregate(
             from(m in SlopDimension.Chat.Message, where: m.channel_id == ^channel.id),
             :count
           ) == 0

    decision = Repo.one!(from(d in ContentModerationDecision, where: d.channel_id == ^channel.id))
    assert decision.outcome == "expired"
    assert decision.category == "uncertain"
  end

  test "queued content is discarded if its channel is archived before retry" do
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Moderated archive race"})

    assert {:ok, {:queued, pending}} =
             Chat.create_message(channel, "archived-queue-visitor", %{
               nickname: "Guest",
               body: "[classifier-error] private queued body"
             })

    channel
    |> Ecto.Changeset.change(archived_at: DateTime.utc_now() |> DateTime.truncate(:second))
    |> Repo.update!()

    Application.put_env(:slop_dimension, :moderation_classifier, JidoClassifier)

    assert :ok = Chat.resolve_pending_submission(pending.id)
    refute Repo.get(PendingSubmission, pending.id)

    assert Repo.aggregate(
             from(m in SlopDimension.Chat.Message, where: m.channel_id == ^channel.id),
             :count
           ) == 0

    decision = Repo.one!(from(d in ContentModerationDecision, where: d.channel_id == ^channel.id))
    assert decision.outcome == "ineligible"
  end

  test "classification emits sanitized telemetry" do
    handler_id = "moderation-test-#{System.unique_integer([:positive])}"

    :ok =
      :telemetry.attach(
        handler_id,
        [:slop_dimension, :moderation, :classification],
        fn _event, measurements, metadata, test_pid ->
          send(test_pid, {:classification_telemetry, measurements, metadata})
        end,
        self()
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)

    assert {:ok, _decision} = Moderation.classify_content("Guest", "telemetry safe")

    assert_receive {:classification_telemetry, %{count: 1, duration_ms: duration}, metadata}
    assert duration >= 0
    assert metadata == %{outcome: :allowed, category: "safe"}
    refute inspect(metadata) =~ "telemetry safe"
  end

  test "message admission enforces the session rate limit before classification" do
    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Moderated rate boundary"})
    visitor_id = "rate-boundary-#{System.unique_integer([:positive])}"

    for number <- 1..6 do
      assert {:ok, _message} =
               Chat.create_message(channel, visitor_id, %{
                 nickname: "Guest",
                 body: "safe message #{number}"
               })
    end

    assert {:error, :rate_limited} =
             Chat.create_message(channel, visitor_id, %{
               nickname: "Guest",
               body: "seventh message"
             })
  end

  test "message admission rechecks active bans at the context boundary" do
    {:ok, admin} =
      SlopDimension.Accounts.create_admin(%{
        email: "classifier-ban-#{System.unique_integer([:positive])}@example.com",
        password: "a sufficiently secure password"
      })

    {:ok, channel} = Chat.create_channel(user_scope(), %{name: "Moderated ban boundary"})
    visitor_id = "banned-classifier-visitor"

    assert {:ok, _ban} =
             Moderation.ban_visitor(admin, %{
               "visitor_id" => visitor_id,
               "reason" => "Test active admission ban",
               "permanent" => true
             })

    assert {:error, :banned} =
             Chat.create_message(channel, visitor_id, %{
               nickname: "Guest",
               body: "must not reach classifier persistence"
             })

    assert Repo.aggregate(
             from(m in SlopDimension.Chat.Message, where: m.channel_id == ^channel.id),
             :count
           ) == 0
  end
end
