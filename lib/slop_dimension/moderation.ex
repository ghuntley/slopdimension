defmodule SlopDimension.Moderation do
  import Ecto.Query, warn: false

  alias Ecto.Multi
  alias SlopDimension.Accounts.Admin
  alias SlopDimension.Chat.{Channel, Message}

  alias SlopDimension.Moderation.{
    AuditEvent,
    Ban,
    ClassifierStats,
    EncryptedInferenceCredential,
    InferenceConfig,
    InferenceCredentials,
    InferenceLoginAttempt,
    InferenceLoginWorker,
    RateLimiter
  }

  @inference_connection_test_timeout 30_000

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

  def inference_models, do: InferenceConfig.models()

  def inference_status do
    config = Repo.get_by(InferenceConfig, singleton: true)

    attempt =
      InferenceLoginAttempt
      |> where([attempt], attempt.status in ["pending", "testing"])
      |> order_by([attempt], desc: attempt.inserted_at, desc: attempt.id)
      |> first()
      |> Repo.one()

    %{
      connected: not is_nil(config) and InferenceConfig.connected?(config),
      provider: "openai_codex",
      model: if(config, do: config.model, else: hd(InferenceConfig.models())),
      credential_expires_at: config && config.credential_expires_at,
      last_verified_at: config && config.last_verified_at,
      last_refreshed_at: config && config.last_refreshed_at,
      last_error_code: config && config.last_error_code,
      login: public_login_attempt(attempt)
    }
  end

  def start_inference_login(%Admin{enabled: true} = admin, model)
      when model in ~w(gpt-5.6-luna gpt-5.6-terra gpt-5.6-sol) do
    oauth = inference_oauth()

    with {:ok, device} <- oauth.request_device_code(),
         {:ok, attempt} <- persist_inference_login(admin, model, device) do
      broadcast_inference_status()
      {:ok, attempt}
    end
  end

  def start_inference_login(%Admin{enabled: true}, _model), do: {:error, :invalid_model}
  def start_inference_login(%Admin{}, _model), do: {:error, :unauthorized}

  def cancel_inference_login(%Admin{enabled: true} = admin) do
    if enabled_admin(Repo, admin.id) do
      now = DateTime.utc_now(:second)

      {count, _rows} =
        InferenceLoginAttempt
        |> where([attempt], attempt.status in ["pending", "testing"])
        |> Repo.update_all(
          set: [
            status: "cancelled",
            device_auth_id: nil,
            user_code: nil,
            verification_url: nil,
            error_code: nil,
            updated_at: now
          ]
        )

      broadcast_inference_status()
      if count > 0, do: :ok, else: {:error, :no_active_login}
    else
      {:error, :unauthorized}
    end
  end

  def cancel_inference_login(%Admin{}), do: {:error, :unauthorized}

  def get_active_inference_login(id) do
    case Repo.get(InferenceLoginAttempt, id) do
      %InferenceLoginAttempt{status: "pending"} = attempt ->
        if DateTime.compare(attempt.expires_at, DateTime.utc_now(:second)) == :gt do
          {:ok, attempt}
        else
          fail_inference_login(attempt, :expired)
          {:error, :expired}
        end

      %InferenceLoginAttempt{} ->
        {:error, :inactive}

      nil ->
        {:error, :not_found}
    end
  end

  def slow_inference_login(%InferenceLoginAttempt{} = attempt) do
    interval = min(attempt.interval_seconds + 5, 60)

    case attempt
         |> InferenceLoginAttempt.changeset(%{interval_seconds: interval})
         |> Repo.update() do
      {:ok, _attempt} -> {:snooze, interval}
      {:error, _changeset} -> {:error, :inference_login_unavailable}
    end
  end

  def fail_inference_login(%InferenceLoginAttempt{} = attempt, reason) do
    status = if reason == :expired, do: "expired", else: "failed"

    _result =
      attempt
      |> InferenceLoginAttempt.changeset(%{
        status: status,
        device_auth_id: nil,
        user_code: nil,
        verification_url: nil,
        error_code: inference_error_code(reason)
      })
      |> Repo.update()

    broadcast_inference_status()
    :ok
  end

  def complete_inference_login(%InferenceLoginAttempt{} = attempt, credentials) do
    provider = inference_provider()

    with %Admin{enabled: true} = admin <- Repo.get(Admin, attempt.admin_id),
         {:ok, decision} <-
           provider.classify("System Check", "Hello, everyone!", attempt.model, credentials,
             timeout: @inference_connection_test_timeout
           ),
         true <- decision.outcome == :allowed,
         {:ok, expires_at} <- InferenceCredentials.credential_expiry(credentials),
         {:ok, _config} <- activate_inference(attempt, admin, credentials, expires_at) do
      broadcast_inference_status()
      :ok
    else
      _other ->
        _revocation = inference_oauth().revoke(credentials)
        {:error, :connection_test_failed}
    end
  end

  def change_inference_model(%Admin{enabled: true} = admin, model)
      when model in ~w(gpt-5.6-luna gpt-5.6-terra gpt-5.6-sol) do
    provider = inference_provider()

    with {:ok, %{credentials: credentials}} <- InferenceCredentials.fetch_active(),
         {:ok, decision} <-
           provider.classify("System Check", "Hello, everyone!", model, credentials,
             timeout: @inference_connection_test_timeout
           ),
         true <- decision.outcome == :allowed,
         {:ok, config} <- update_inference_model(admin, model) do
      broadcast_inference_status()
      {:ok, config}
    else
      false -> {:error, :connection_test_failed}
      {:error, reason} -> {:error, reason}
    end
  end

  def change_inference_model(%Admin{enabled: true}, _model), do: {:error, :invalid_model}
  def change_inference_model(%Admin{}, _model), do: {:error, :unauthorized}

  def disconnect_inference(%Admin{enabled: true} = admin) do
    result =
      Repo.transaction(fn ->
        current_admin = enabled_admin(Repo, admin.id)

        config =
          Repo.one(
            from config in InferenceConfig,
              where: config.singleton == true,
              lock: "FOR UPDATE"
          )

        with %Admin{} = current_admin <- current_admin,
             %InferenceConfig{} <- config,
             true <- InferenceConfig.connected?(config),
             {:ok, credentials} <- InferenceCredentials.decrypt(config) do
          revocation = inference_oauth().revoke(credentials)

          changes = %{
            credential_ciphertext: nil,
            credential_nonce: nil,
            credential_auth_tag: nil,
            credential_key_version: nil,
            credential_expires_at: nil,
            last_error_code: nil
          }

          with {:ok, updated} <- config |> InferenceConfig.changeset(changes) |> Repo.update(),
               {:ok, _audit} <-
                 insert_audit(
                   Repo,
                   current_admin,
                   "inference.disconnected",
                   "moderation_inference_config",
                   updated.id,
                   "Disconnected from the admin console",
                   %{
                     "provider" => updated.provider,
                     "model" => updated.model,
                     "revocation" => if(revocation == :ok, do: "succeeded", else: "failed")
                   }
                 ) do
            {:ok, revocation}
          else
            {:error, reason} -> Repo.rollback(reason)
          end
        else
          _other -> Repo.rollback(:inference_not_connected)
        end
      end)

    case result do
      {:ok, {:ok, revocation}} ->
        broadcast_inference_status()
        {:ok, revocation}

      {:error, reason} ->
        {:error, reason}
    end
  end

  def disconnect_inference(%Admin{}), do: {:error, :unauthorized}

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

  def regenerate_media(%Admin{enabled: true} = admin, %MessageMedia{} = media) do
    Multi.new()
    |> Multi.update(:media, Media.regenerate_changeset(media))
    |> Oban.insert(
      :media_job,
      EncodeWorker.new(
        %{
          message_id: media.message_id,
          regenerate: true,
          video_prompt_revision: Media.channel_video_prompt_revision(media.channel_id)
        },
        unique: false
      )
    )
    |> Multi.run(:audit, fn repo, %{media: updated} ->
      insert_audit(
        repo,
        admin,
        "media.regenerated",
        "message_media",
        updated.id,
        "Manual regeneration from admin console",
        %{
          "message_id" => updated.message_id,
          "channel_id" => updated.channel_id
        }
      )
    end)
    |> Repo.transaction()
    |> unwrap(:media)
  end

  def regenerate_media(%Admin{}, %MessageMedia{}), do: {:error, :unauthorized}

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
    |> Multi.run(:prompt_backfill, fn _repo, %{channel: updated} ->
      if updated.video_prompt_revision > channel.video_prompt_revision do
        Oban.insert(Media.prompt_backfill_job(updated))
      else
        {:ok, :unchanged}
      end
    end)
    |> Multi.run(:audit, fn repo, %{channel: updated} ->
      insert_audit(repo, admin, "channel.updated", "channel", updated.id, reason, %{
        "video_prompt_changed" => updated.video_prompt_revision > channel.video_prompt_revision
      })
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

  defp persist_inference_login(admin, model, device) do
    now = DateTime.utc_now(:second)

    Multi.new()
    |> Multi.run(:admin, fn repo, _changes ->
      case enabled_admin(repo, admin.id) do
        %Admin{} = current_admin -> {:ok, current_admin}
        nil -> {:error, :unauthorized}
      end
    end)
    |> Multi.update_all(
      :cancel_previous,
      where(InferenceLoginAttempt, [attempt], attempt.status in ["pending", "testing"]),
      set: [
        status: "cancelled",
        device_auth_id: nil,
        user_code: nil,
        verification_url: nil,
        updated_at: now
      ]
    )
    |> Multi.insert(
      :attempt,
      %InferenceLoginAttempt{admin_id: admin.id}
      |> InferenceLoginAttempt.changeset(%{
        model: model,
        status: "pending",
        device_auth_id: device.device_auth_id,
        user_code: device.user_code,
        verification_url: device.verification_url,
        interval_seconds: device.interval_seconds,
        expires_at: DateTime.add(now, 15, :minute)
      })
    )
    |> Oban.insert(:login_job, fn %{attempt: attempt} ->
      InferenceLoginWorker.new(%{attempt_id: attempt.id},
        unique: [period: 900, fields: [:worker, :args]]
      )
    end)
    |> Repo.transaction()
    |> unwrap(:attempt)
  end

  defp activate_inference(attempt, admin, credentials, expires_at) do
    now = DateTime.utc_now(:second)
    encrypted = EncryptedInferenceCredential.encrypt(credentials)

    Repo.transaction(fn ->
      locked_attempt =
        Repo.one(
          from item in InferenceLoginAttempt,
            where: item.id == ^attempt.id and item.status == "pending",
            lock: "FOR UPDATE"
        )

      current_admin = Repo.get(Admin, admin.id)

      if locked_attempt && current_admin && current_admin.enabled do
        config =
          Repo.one(
            from config in InferenceConfig,
              where: config.singleton == true,
              lock: "FOR UPDATE"
          ) || %InferenceConfig{}

        attrs =
          Map.merge(encrypted, %{
            model: attempt.model,
            credential_expires_at: expires_at,
            last_verified_at: now,
            last_refreshed_at: now,
            last_error_code: nil
          })

        with {:ok, config} <-
               config |> InferenceConfig.changeset(attrs) |> Repo.insert_or_update(),
             {:ok, _attempt} <-
               locked_attempt
               |> InferenceLoginAttempt.changeset(%{
                 status: "connected",
                 device_auth_id: nil,
                 user_code: nil,
                 verification_url: nil,
                 error_code: nil
               })
               |> Repo.update(),
             {:ok, _audit} <-
               insert_audit(
                 Repo,
                 current_admin,
                 "inference.connected",
                 "moderation_inference_config",
                 config.id,
                 "Connected from the admin console",
                 %{"provider" => config.provider, "model" => config.model}
               ) do
          config
        else
          {:error, reason} -> Repo.rollback(reason)
        end
      else
        Repo.rollback(:login_no_longer_authorized)
      end
    end)
  end

  defp update_inference_model(admin, model) do
    Multi.new()
    |> Multi.run(:admin, fn repo, _changes ->
      case enabled_admin(repo, admin.id) do
        %Admin{} = current_admin -> {:ok, current_admin}
        nil -> {:error, :unauthorized}
      end
    end)
    |> Multi.run(:config, fn repo, _changes ->
      config =
        repo.one(
          from config in InferenceConfig,
            where: config.singleton == true,
            lock: "FOR UPDATE"
        )

      if config && InferenceConfig.connected?(config) do
        config
        |> InferenceConfig.changeset(%{model: model, last_error_code: nil})
        |> repo.update()
      else
        {:error, :inference_not_connected}
      end
    end)
    |> Multi.run(:audit, fn repo, %{admin: current_admin, config: config} ->
      insert_audit(
        repo,
        current_admin,
        "inference.model_changed",
        "moderation_inference_config",
        config.id,
        "Changed from the admin console",
        %{"provider" => config.provider, "model" => config.model}
      )
    end)
    |> Repo.transaction()
    |> unwrap(:config)
  end

  defp public_login_attempt(nil), do: nil

  defp public_login_attempt(attempt) do
    %{
      id: attempt.id,
      model: attempt.model,
      status: attempt.status,
      user_code: attempt.user_code,
      verification_url: attempt.verification_url,
      interval_seconds: attempt.interval_seconds,
      expires_at: attempt.expires_at,
      error_code: attempt.error_code
    }
  end

  defp inference_oauth do
    Application.get_env(
      :slop_dimension,
      :inference_oauth_client,
      SlopDimension.Moderation.InferenceOAuth
    )
  end

  defp enabled_admin(repo, id) do
    repo.one(from admin in Admin, where: admin.id == ^id and admin.enabled == true)
  end

  defp inference_provider do
    Application.get_env(
      :slop_dimension,
      :inference_provider_client,
      SlopDimension.Moderation.InferenceProvider
    )
  end

  defp inference_error_code(reason)
       when reason in [
              :connection_test_failed,
              :device_login_failed,
              :invalid_oauth_response,
              :missing_chatgpt_account,
              :missing_token_expiry,
              :oauth_unavailable,
              :token_exchange_failed
            ],
       do: Atom.to_string(reason)

  defp inference_error_code(:expired), do: nil
  defp inference_error_code(_reason), do: "inference_login_failed"

  defp broadcast_inference_status do
    Phoenix.PubSub.broadcast(
      SlopDimension.PubSub,
      "admin:moderation_inference",
      {:moderation_inference_updated, inference_status()}
    )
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
