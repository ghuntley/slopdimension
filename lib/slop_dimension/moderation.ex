defmodule SlopDimension.Moderation do
  import Ecto.Query, warn: false

  alias Ecto.Multi
  alias SlopDimension.Accounts.Admin
  alias SlopDimension.Chat.{Channel, Message}
  alias SlopDimension.Moderation.{AuditEvent, Ban, ClassifierStats, RateLimiter}
  alias SlopDimension.Repo
  alias SlopDimension.Media
  alias SlopDimension.Media.{EncodeWorker, MessageMedia}
  alias SlopDimension.Moderation.{ContentModerationDecision, PendingSubmission}

  def allow_action(visitor_id, action) do
    visitor_id |> SlopDimension.Accounts.canonical_visitor_id() |> RateLimiter.allow?(action)
  end

  def rate_limit_activity, do: RateLimiter.activity()

  def classify_content(nickname, body, opts \\ []) do
    classifier =
      Application.get_env(
        :slop_dimension,
        :moderation_classifier,
        SlopDimension.Moderation.JidoClassifier
      )

    started_at = System.monotonic_time(:millisecond)
    result = classifier.classify(nickname, body, opts)
    duration_ms = System.monotonic_time(:millisecond) - started_at
    ClassifierStats.record(result, duration_ms)

    {outcome, category} =
      case result do
        {:ok, decision} -> {decision.outcome, decision.category}
        {:error, _reason} -> {:error, "unavailable"}
      end

    :telemetry.execute(
      [:slop_dimension, :moderation, :classification],
      %{count: 1, duration_ms: duration_ms},
      %{outcome: outcome, category: category}
    )

    result
  end

  def moderation_operations do
    pending_count = Repo.aggregate(PendingSubmission, :count)

    oldest_pending_at =
      PendingSubmission
      |> select([p], min(p.inserted_at))
      |> Repo.one()

    decisions =
      ContentModerationDecision
      |> group_by([d], [d.outcome, d.category])
      |> select([d], {{d.outcome, d.category}, count(d.id)})
      |> Repo.all()
      |> Map.new()

    pool =
      try do
        Jido.Agent.WorkerPool.status(SlopDimension.Jido, :content_moderators)
      catch
        :exit, _reason -> %{state: :unavailable, available: 0, overflow: 0, checked_out: 0}
      end

    %{
      pending_count: pending_count,
      oldest_pending_at: oldest_pending_at,
      oldest_pending_age_seconds:
        if(oldest_pending_at,
          do: max(DateTime.diff(DateTime.utc_now(:second), oldest_pending_at, :second), 0),
          else: 0
        ),
      decisions: decisions,
      pool: pool,
      runtime: ClassifierStats.snapshot()
    }
  end

  def recent_moderation_decisions(limit \\ 100) do
    ContentModerationDecision
    |> order_by([d], desc: d.inserted_at, desc: d.id)
    |> limit(^limit)
    |> Repo.all()
  end

  def list_audit_events(limit \\ 100, filter \\ "") do
    query = AuditEvent

    query =
      if String.trim(filter) == "" do
        query
      else
        pattern = "%#{String.trim(filter)}%"

        where(
          query,
          [a],
          ilike(a.action, ^pattern) or ilike(a.target_type, ^pattern) or ilike(a.reason, ^pattern)
        )
      end

    query
    |> order_by([a], desc: a.inserted_at, desc: a.id)
    |> limit(^limit)
    |> preload(:admin)
    |> Repo.all()
  end

  def list_bans do
    Ban |> order_by([b], desc: b.inserted_at) |> preload([:created_by, :revoked_by]) |> Repo.all()
  end

  def active_ban(visitor_id, ip_hash \\ nil, now \\ DateTime.utc_now(:second)) do
    active_ban(Repo, visitor_id, ip_hash, now)
  end

  def active_ban(repo, visitor_id, ip_hash, now) do
    visitor_ids = SlopDimension.Accounts.identity_ids(visitor_id)

    query =
      Ban
      |> where([b], is_nil(b.revoked_at))
      |> where([b], is_nil(b.expires_at) or b.expires_at > ^now)

    query =
      if ip_hash do
        where(query, [b], b.visitor_id in ^visitor_ids or b.ip_hash == ^ip_hash)
      else
        where(query, [b], b.visitor_id in ^visitor_ids)
      end

    query
    |> order_by([b], desc: b.inserted_at)
    |> first()
    |> repo.one()
  end

  def ban_visitor(%Admin{enabled: true} = admin, attrs) do
    Multi.new()
    |> Multi.insert(:ban, %Ban{created_by_id: admin.id} |> Ban.changeset(default_expiry(attrs)))
    |> Multi.run(:audit, fn repo, %{ban: ban} ->
      insert_audit(repo, admin, "ban.created", "visitor", ban.visitor_id, ban.reason, %{
        "ban_id" => ban.id,
        "expires_at" => ban.expires_at
      })
    end)
    |> Repo.transaction()
    |> unwrap(:ban)
  end

  def ban_visitor(%Admin{}, _attrs), do: {:error, :unauthorized}

  def revoke_ban(%Admin{enabled: true} = admin, %Ban{} = ban, reason) do
    now = DateTime.utc_now(:second)

    Multi.new()
    |> Multi.update(:ban, Ecto.Changeset.change(ban, revoked_at: now, revoked_by_id: admin.id))
    |> Multi.run(:audit, fn repo, %{ban: updated} ->
      insert_audit(repo, admin, "ban.revoked", "ban", updated.id, reason, %{})
    end)
    |> Repo.transaction()
    |> unwrap(:ban)
  end

  def revoke_ban(%Admin{}, %Ban{}, _reason), do: {:error, :unauthorized}

  def update_ban(%Admin{enabled: true} = admin, %Ban{} = ban, attrs, reason) do
    Multi.new()
    |> Multi.update(:ban, Ban.changeset(ban, attrs))
    |> Multi.run(:audit, fn repo, %{ban: updated} ->
      insert_audit(repo, admin, "ban.updated", "ban", updated.id, reason, %{
        "expires_at" => updated.expires_at
      })
    end)
    |> Repo.transaction()
    |> unwrap(:ban)
  end

  def update_ban(%Admin{}, %Ban{}, _attrs, _reason), do: {:error, :unauthorized}

  def delete_message(%Admin{enabled: true} = admin, %Message{} = message, reason) do
    changes = %{
      deleted_at: DateTime.utc_now(:second),
      deleted_by_id: admin.id,
      deletion_reason: reason
    }

    Multi.new()
    |> Multi.update(:message, Ecto.Changeset.change(message, changes))
    |> Multi.run(:media, fn repo, %{message: updated} ->
      Media.hide_message(repo, updated.id)
    end)
    |> Multi.run(:audit, fn repo, %{message: updated} ->
      insert_audit(repo, admin, "message.deleted", "message", updated.id, reason, %{
        "channel_id" => updated.channel_id
      })
    end)
    |> Repo.transaction()
    |> case do
      {:ok, %{message: updated, media: media}} ->
        Media.broadcast_hidden(media)

        Phoenix.PubSub.broadcast(
          SlopDimension.PubSub,
          SlopDimension.Chat.room_topic(updated.channel_id),
          {:message_deleted, updated}
        )

        {:ok, updated}

      {:error, _step, reason, _changes} ->
        {:error, reason}
    end
  end

  def delete_message(%Admin{}, %Message{}, _reason), do: {:error, :unauthorized}

  def retry_media(%Admin{enabled: true} = admin, %MessageMedia{} = media) do
    Multi.new()
    |> Multi.update(:media, Media.retry_changeset(media))
    |> Oban.insert(
      :media_job,
      EncodeWorker.new(%{message_id: media.message_id}, unique: false)
    )
    |> Multi.run(:audit, fn repo, %{media: updated} ->
      insert_audit(
        repo,
        admin,
        "media.retried",
        "message_media",
        updated.id,
        "Manual retry from admin console",
        %{
          "message_id" => updated.message_id,
          "channel_id" => updated.channel_id
        }
      )
    end)
    |> Repo.transaction()
    |> unwrap(:media)
  end

  def retry_media(%Admin{}, %MessageMedia{}), do: {:error, :unauthorized}

  def archive_channel(%Admin{enabled: true} = admin, %Channel{} = channel, reason) do
    update_channel_state(admin, channel, reason, :archive)
  end

  def archive_channel(%Admin{}, %Channel{}, _reason), do: {:error, :unauthorized}

  def restore_channel(%Admin{enabled: true} = admin, %Channel{} = channel, reason) do
    update_channel_state(admin, channel, reason, :restore)
  end

  def restore_channel(%Admin{}, %Channel{}, _reason), do: {:error, :unauthorized}

  def update_channel(%Admin{enabled: true} = admin, %Channel{} = channel, attrs, reason) do
    Multi.new()
    |> Multi.update(:channel, Channel.changeset(channel, attrs))
    |> Multi.run(:audit, fn repo, %{channel: updated} ->
      insert_audit(repo, admin, "channel.updated", "channel", updated.id, reason, %{})
    end)
    |> Repo.transaction()
    |> case do
      {:ok, %{channel: updated}} ->
        Phoenix.PubSub.broadcast(
          SlopDimension.PubSub,
          SlopDimension.Chat.room_topic(updated),
          {:channel_state, updated}
        )

        Phoenix.PubSub.broadcast(SlopDimension.PubSub, "channels", {:channel_state, updated})

        {:ok, updated}

      {:error, _step, reason, _changes} ->
        {:error, reason}
    end
  end

  def update_channel(%Admin{}, %Channel{}, _attrs, _reason), do: {:error, :unauthorized}

  def hash_ip(ip) when is_tuple(ip) do
    ip |> :inet.ntoa() |> to_string() |> hash_ip()
  end

  def hash_ip(ip) when is_binary(ip) do
    secret = Application.fetch_env!(:slop_dimension, :ip_hash_secret)
    :crypto.mac(:hmac, :sha256, secret, String.trim(ip)) |> Base.url_encode64(padding: false)
  end

  defp update_channel_state(admin, channel, reason, action) do
    attrs =
      case action do
        :archive -> %{archived_at: DateTime.utc_now(:second), archived_by_id: admin.id}
        :restore -> %{archived_at: nil, archived_by_id: nil}
      end

    Multi.new()
    |> Multi.update(:channel, Ecto.Changeset.change(channel, attrs))
    |> Multi.run(:audit, fn repo, %{channel: updated} ->
      insert_audit(repo, admin, "channel.#{action}d", "channel", updated.id, reason, %{})
    end)
    |> Repo.transaction()
    |> case do
      {:ok, %{channel: updated}} ->
        Phoenix.PubSub.broadcast(
          SlopDimension.PubSub,
          SlopDimension.Chat.room_topic(updated),
          {:channel_state, updated}
        )

        Phoenix.PubSub.broadcast(SlopDimension.PubSub, "channels", {:channel_state, updated})

        {:ok, updated}

      {:error, _step, reason, _changes} ->
        {:error, reason}
    end
  end

  defp insert_audit(repo, admin, action, type, id, reason, metadata) do
    %AuditEvent{admin_id: admin.id}
    |> AuditEvent.changeset(%{
      action: action,
      target_type: type,
      target_id: to_string(id),
      reason: reason,
      metadata: metadata
    })
    |> repo.insert()
  end

  defp default_expiry(attrs) do
    attrs = Map.new(attrs)

    cond do
      Map.get(attrs, "permanent") in [true, "true", "on"] -> Map.put(attrs, "expires_at", nil)
      Map.get(attrs, "expires_at") not in [nil, ""] -> attrs
      true -> Map.put(attrs, "expires_at", DateTime.add(DateTime.utc_now(:second), 24, :hour))
    end
  end

  defp unwrap({:ok, changes}, key), do: {:ok, Map.fetch!(changes, key)}
  defp unwrap({:error, _step, reason, _changes}, _key), do: {:error, reason}
end
