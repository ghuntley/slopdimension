defmodule SlopDimension.Chat do
  import Ecto.Query, warn: false

  alias SlopDimension.Chat.{Channel, Message}
  alias SlopDimension.Accounts.{Scope, User}
  alias SlopDimension.Media
  alias SlopDimension.Moderation
  alias SlopDimension.Moderation.{Classification, ContentModerationDecision}
  alias SlopDimension.Moderation.{EncryptedSubmission, PendingSubmission, PendingSubmissionWorker}
  alias SlopDimension.Repo

  @history_limit 100

  def list_channels do
    Channel
    |> where([c], is_nil(c.archived_at))
    |> order_by([c], asc: c.name, asc: c.id)
    |> Repo.all()
  end

  def next_public_channel(%Channel{} = channel, direction)
      when direction in [:next, :previous] do
    channels = list_channels()

    case Enum.find_index(channels, &(&1.id == channel.id)) do
      nil -> adjacent_to_archived(channels, channel, direction)
      index -> Enum.at(channels, wrapped_index(index, length(channels), direction))
    end
  end

  def public_channel_number(%Channel{id: channel_id}) do
    case Enum.find_index(list_channels(), &(&1.id == channel_id)) do
      nil -> nil
      index -> index + 1
    end
  end

  def list_all_channels do
    Channel |> order_by([c], asc: c.name) |> Repo.all()
  end

  def stats do
    %{
      channels: Repo.aggregate(from(c in Channel, where: is_nil(c.archived_at)), :count),
      messages: Repo.aggregate(Message, :count),
      recent_messages:
        Repo.aggregate(from(m in Message, where: m.inserted_at > ago(24, "hour")), :count)
    }
  end

  def get_channel!(id), do: Repo.get!(Channel, id)

  def get_channel_by_slug(slug) when is_binary(slug) do
    Repo.get_by(Channel, slug: Channel.slugify(slug))
  end

  def get_public_channel_by_slug(slug) do
    Channel
    |> where([c], c.slug == ^Channel.slugify(slug) and is_nil(c.archived_at))
    |> Repo.one()
  end

  def create_channel(%Scope{user: %User{confirmed_at: %DateTime{}} = user}, attrs) do
    channel = %Channel{created_by_user_id: user.id}

    case channel |> Channel.changeset(attrs) |> Repo.insert() do
      {:ok, channel} = result ->
        Phoenix.PubSub.broadcast(SlopDimension.PubSub, "channels", {:channel_created, channel})
        result

      error ->
        error
    end
  end

  def create_channel(%Scope{}, _attrs), do: {:error, :unauthorized}

  def change_channel(channel, attrs \\ %{}), do: Channel.changeset(channel, attrs)

  def update_channel(%Channel{} = channel, attrs) do
    channel |> Channel.changeset(attrs) |> Repo.update()
  end

  def recent_messages(%Channel{id: channel_id}, limit \\ @history_limit) do
    Message
    |> where([m], m.channel_id == ^channel_id)
    |> order_by([m], desc: m.inserted_at, desc: m.id)
    |> limit(^min(limit, @history_limit))
    |> preload(:feed_item)
    |> Repo.all()
    |> Enum.reverse()
  end

  def get_message!(id), do: Repo.get!(Message, id)

  def change_message(message \\ %Message{}, attrs \\ %{}), do: Message.changeset(message, attrs)

  def create_message(channel, visitor_id, attrs),
    do: create_message(channel, visitor_id, nil, attrs)

  def create_message(%Channel{posting_mode: "feed_only"}, _visitor_id, _ip_hash, _attrs),
    do: {:error, :feed_only}

  def create_message(%Channel{archived_at: nil} = channel, visitor_id, ip_hash, attrs)
      when is_binary(visitor_id) do
    visitor_id = SlopDimension.Accounts.canonical_visitor_id(visitor_id)

    with nil <- Moderation.active_ban(visitor_id, ip_hash),
         :ok <- Moderation.allow_action(visitor_id, :message) do
      admit_message(channel, visitor_id, ip_hash, attrs)
    else
      %SlopDimension.Moderation.Ban{} -> {:error, :banned}
      {:error, :rate_limited} = error -> error
    end
  end

  def create_message(%Channel{}, _visitor_id, _ip_hash, _attrs), do: {:error, :archived}

  defp admit_message(channel, visitor_id, ip_hash, attrs) do
    changeset =
      %Message{
        channel_id: channel.id,
        visitor_id: visitor_id,
        ip_hash: normalize_ip_hash(ip_hash)
      }
      |> Message.changeset(attrs)

    if changeset.valid? do
      normalized = Ecto.Changeset.apply_changes(changeset)
      fingerprint = EncryptedSubmission.fingerprint(normalized.nickname, normalized.body)

      case Moderation.classify_content(normalized.nickname, normalized.body, timeout: 3_000) do
        {:ok, %Classification{outcome: :allowed} = decision} ->
          persist_approved(changeset, channel.id, fingerprint, decision, "synchronous")

        {:ok, %Classification{outcome: :rejected} = decision} ->
          with {:ok, _record} <-
                 insert_decision(channel.id, nil, fingerprint, decision, "synchronous") do
            {:error, {:moderated, decision.category}}
          end

        {:error, _reason} ->
          queue_submission(channel, visitor_id, ip_hash, normalized, fingerprint)
      end
    else
      {:error, changeset}
    end
  end

  def resolve_pending_submission(id, now \\ DateTime.utc_now(:second)) do
    case Repo.get(PendingSubmission, id) do
      nil -> :ok
      pending -> resolve_pending(pending, now)
    end
  end

  def room_topic(%Channel{id: id}), do: room_topic(id)
  def room_topic(id) when is_integer(id), do: "room:#{id}"
  def visitor_topic(visitor_id) when is_binary(visitor_id), do: "visitor:#{visitor_id}"

  def broadcast_message(message) do
    Phoenix.PubSub.broadcast(
      SlopDimension.PubSub,
      room_topic(message.channel_id),
      {:message_created, message}
    )

    Media.broadcast_playback_snapshot(message.channel_id)

    :ok
  end

  def publish_feed_item(item, channel_id, attrs, %Classification{outcome: :rejected} = decision) do
    now = DateTime.utc_now(:second)

    Ecto.Multi.new()
    |> Ecto.Multi.insert(
      :moderation_decision,
      decision_changeset(channel_id, nil, attrs.content_fingerprint, decision, "feed")
    )
    |> Ecto.Multi.update(
      :feed_item,
      SlopDimension.Feeds.Item.changeset(
        item,
        Map.merge(attrs, %{status: "rejected", processed_at: now, attempts: item.attempts + 1})
      )
    )
    |> Repo.transaction()
    |> case do
      {:ok, _} -> {:error, {:moderated, decision.category}}
      {:error, _step, reason, _} -> {:error, reason}
    end
  end

  def publish_feed_item(item, channel_id, attrs, %Classification{outcome: :allowed} = decision) do
    now = DateTime.utc_now(:second)
    fingerprint = attrs.content_fingerprint
    body = feed_message_body(attrs)

    message_changeset =
      %Message{channel_id: channel_id, visitor_id: "system:#{attrs.publisher_key}"}
      |> Message.changeset(%{nickname: attrs.publisher_name, body: body})

    Ecto.Multi.new()
    |> Ecto.Multi.run(:locked_item, fn repo, _ ->
      case repo.one(
             from i in SlopDimension.Feeds.Item,
               where: i.id == ^item.id and i.status in ["discovered", "processing"],
               lock: "FOR UPDATE"
           ) do
        nil -> {:error, :already_processed}
        locked -> {:ok, locked}
      end
    end)
    |> Ecto.Multi.insert(:message, message_changeset)
    |> Media.enqueue_for_message(:message)
    |> Ecto.Multi.insert(:moderation_decision, fn %{message: message} ->
      decision_changeset(channel_id, message.id, fingerprint, decision, "feed")
    end)
    |> Ecto.Multi.update(:feed_item, fn %{locked_item: locked, message: message} ->
      SlopDimension.Feeds.Item.changeset(
        locked,
        Map.merge(attrs, %{
          message_id: message.id,
          status: "accepted",
          processed_at: now,
          attempts: locked.attempts + 1,
          last_error_code: nil
        })
      )
    end)
    |> Repo.transaction()
    |> case do
      {:ok, %{message: message, feed_item: feed_item}} ->
        message = %{Repo.preload(message, :feed_item, force: true) | feed_item: feed_item}
        broadcast_message(message)
        {:ok, message}

      {:error, :locked_item, :already_processed, _} ->
        :ok

      {:error, _step, reason, _} ->
        {:error, reason}
    end
  end

  defp feed_message_body(attrs) do
    [attrs.headline, attrs.description, attrs.source_url]
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.join("\n\n")
    |> String.graphemes()
    |> Enum.take(500)
    |> Enum.join()
  end

  defp persist_approved(changeset, channel_id, fingerprint, decision, source) do
    visitor_id = Ecto.Changeset.get_field(changeset, :visitor_id)
    ip_hash = Ecto.Changeset.get_field(changeset, :ip_hash)

    Ecto.Multi.new()
    |> Ecto.Multi.run(:eligibility, fn repo, _changes ->
      ensure_eligible(repo, channel_id, visitor_id, ip_hash)
    end)
    |> Ecto.Multi.insert(:message, changeset)
    |> Media.enqueue_for_message(:message)
    |> Ecto.Multi.insert(:moderation_decision, fn %{message: message} ->
      decision_changeset(channel_id, message.id, fingerprint, decision, source)
    end)
    |> Repo.transaction()
    |> case do
      {:ok, %{message: message}} -> {:ok, message}
      {:error, :eligibility, reason, _changes} -> {:error, reason}
      {:error, _step, reason, _changes} -> {:error, reason}
    end
  end

  defp queue_submission(channel, visitor_id, ip_hash, normalized, fingerprint) do
    encrypted =
      EncryptedSubmission.encrypt(%{
        "visitor_id" => visitor_id,
        "ip_hash" => ip_hash,
        "nickname" => normalized.nickname,
        "body" => normalized.body
      })

    attrs =
      encrypted
      |> Map.put(:channel_id, channel.id)
      |> Map.put(:content_fingerprint, fingerprint)
      |> Map.put(:expires_at, DateTime.add(DateTime.utc_now(:second), 15, :minute))

    Ecto.Multi.new()
    |> Ecto.Multi.insert(:pending, PendingSubmission.changeset(%PendingSubmission{}, attrs))
    |> Oban.insert(:moderation_job, fn %{pending: pending} ->
      PendingSubmissionWorker.new(%{pending_submission_id: pending.id})
    end)
    |> Repo.transaction()
    |> case do
      {:ok, %{pending: pending}} -> {:ok, {:queued, pending}}
      {:error, _step, reason, _changes} -> {:error, reason}
    end
  end

  defp resolve_pending(pending, now) do
    with {:ok, payload} <- EncryptedSubmission.decrypt(pending) do
      cond do
        DateTime.compare(pending.expires_at, now) != :gt ->
          finish_pending(pending, payload, :expired, "uncertain", 0, "system", now)

        channel = Repo.get(Channel, pending.channel_id) ->
          resolve_pending_for_channel(pending, payload, channel, now)

        true ->
          finish_pending(pending, payload, :ineligible, "uncertain", 0, "system", now)
      end
    else
      {:error, _reason} ->
        finish_pending(pending, %{}, :ineligible, "uncertain", 0, "system", now)
    end
  end

  defp resolve_pending_for_channel(pending, payload, channel, now) do
    visitor_id = SlopDimension.Accounts.canonical_visitor_id(payload["visitor_id"])
    payload = Map.put(payload, "visitor_id", visitor_id)
    ip_hash = payload["ip_hash"]

    cond do
      not is_nil(channel.archived_at) or
          not is_nil(Moderation.active_ban(visitor_id, ip_hash, now)) ->
        finish_pending(pending, payload, :ineligible, "uncertain", 0, "system", now)

      true ->
        case Moderation.classify_content(payload["nickname"], payload["body"], timeout: 10_000) do
          {:ok, %Classification{outcome: :allowed} = decision} ->
            publish_pending(pending, payload, channel, decision)

          {:ok, %Classification{outcome: :rejected} = decision} ->
            finish_pending(
              pending,
              payload,
              :rejected,
              decision.category,
              decision.confidence,
              decision.model,
              now,
              decision
            )

          {:error, reason} ->
            {:error, reason}
        end
    end
  end

  defp publish_pending(pending, payload, channel, decision) do
    changeset =
      %Message{
        channel_id: channel.id,
        visitor_id: payload["visitor_id"],
        ip_hash: normalize_ip_hash(payload["ip_hash"])
      }
      |> Message.changeset(%{nickname: payload["nickname"], body: payload["body"]})

    Ecto.Multi.new()
    |> Ecto.Multi.run(:locked_pending, fn repo, _changes ->
      query = from(p in PendingSubmission, where: p.id == ^pending.id, lock: "FOR UPDATE")

      case repo.one(query) do
        nil -> {:error, :already_resolved}
        locked -> {:ok, locked}
      end
    end)
    |> Ecto.Multi.run(:eligibility, fn repo, _changes ->
      ensure_eligible(
        repo,
        channel.id,
        payload["visitor_id"],
        normalize_ip_hash(payload["ip_hash"])
      )
    end)
    |> Ecto.Multi.insert(:message, changeset)
    |> Media.enqueue_for_message(:message)
    |> Ecto.Multi.insert(:moderation_decision, fn %{message: message} ->
      decision_changeset(channel.id, message.id, pending.content_fingerprint, decision, "queued")
    end)
    |> Ecto.Multi.delete(:delete_pending, fn %{locked_pending: locked} -> locked end)
    |> Repo.transaction()
    |> case do
      {:ok, %{message: message}} ->
        broadcast_message(message)
        notify_moderation(payload, pending.id, :published, "safe")
        :ok

      {:error, :locked_pending, :already_resolved, _changes} ->
        :ok

      {:error, :eligibility, _reason, _changes} ->
        finish_pending(
          pending,
          payload,
          :ineligible,
          "uncertain",
          0,
          "system",
          DateTime.utc_now(:second)
        )

      {:error, _step, reason, _changes} ->
        {:error, reason}
    end
  end

  defp finish_pending(
         pending,
         payload,
         outcome,
         category,
         confidence,
         model,
         _now,
         decision \\ nil
       ) do
    decision =
      decision ||
        %Classification{
          outcome: :rejected,
          category: category,
          flags: [],
          confidence: confidence,
          policy_version: Classification.policy_version(),
          model: model,
          latency_ms: 0
        }

    Ecto.Multi.new()
    |> Ecto.Multi.run(:locked_pending, fn repo, _changes ->
      query = from(p in PendingSubmission, where: p.id == ^pending.id, lock: "FOR UPDATE")

      case repo.one(query) do
        nil -> {:error, :already_resolved}
        locked -> {:ok, locked}
      end
    end)
    |> Ecto.Multi.insert(
      :moderation_decision,
      decision_changeset(
        pending.channel_id,
        nil,
        pending.content_fingerprint,
        decision,
        "queued",
        Atom.to_string(outcome)
      )
    )
    |> Ecto.Multi.delete(:delete_pending, fn %{locked_pending: locked} -> locked end)
    |> Repo.transaction()
    |> case do
      {:ok, _changes} ->
        notify_moderation(payload, pending.id, outcome, category)
        :ok

      {:error, :locked_pending, :already_resolved, _changes} ->
        :ok

      {:error, _step, reason, _changes} ->
        {:error, reason}
    end
  end

  defp insert_decision(channel_id, message_id, fingerprint, decision, source) do
    channel_id
    |> decision_changeset(message_id, fingerprint, decision, source)
    |> Repo.insert()
  end

  defp decision_changeset(channel_id, message_id, fingerprint, decision, source, outcome \\ nil) do
    ContentModerationDecision.changeset(%ContentModerationDecision{}, %{
      outcome: outcome || Atom.to_string(decision.outcome),
      category: decision.category,
      flags: decision.flags,
      confidence: decision.confidence,
      policy_version: decision.policy_version,
      model: decision.model,
      latency_ms: decision.latency_ms,
      source: source,
      content_fingerprint: fingerprint,
      channel_id: channel_id,
      message_id: message_id
    })
  end

  defp notify_moderation(%{"visitor_id" => visitor_id}, pending_id, outcome, category)
       when is_binary(visitor_id) do
    Phoenix.PubSub.broadcast(
      SlopDimension.PubSub,
      visitor_topic(visitor_id),
      {:moderation_result, pending_id, outcome, category}
    )
  end

  defp notify_moderation(_payload, _pending_id, _outcome, _category), do: :ok

  defp ensure_eligible(repo, channel_id, visitor_id, ip_hash) do
    channel =
      repo.one(from(c in Channel, where: c.id == ^channel_id, lock: "FOR UPDATE"))

    cond do
      is_nil(channel) or not is_nil(channel.archived_at) ->
        {:error, :archived}

      Moderation.active_ban(repo, visitor_id, ip_hash, DateTime.utc_now(:second)) ->
        {:error, :banned}

      true ->
        {:ok, channel}
    end
  end

  defp normalize_ip_hash(value) when is_binary(value) do
    if value =~ ~r/^[A-Za-z0-9_-]{43}$/, do: value
  end

  defp normalize_ip_hash(_value), do: nil

  defp wrapped_index(_index, 0, _direction), do: nil
  defp wrapped_index(index, length, :next), do: rem(index + 1, length)
  defp wrapped_index(index, length, :previous), do: rem(index - 1 + length, length)

  defp adjacent_to_archived([], _channel, _direction), do: nil

  defp adjacent_to_archived(channels, channel, :next) do
    Enum.find(channels, &(channel_order(&1) > channel_order(channel))) || hd(channels)
  end

  defp adjacent_to_archived(channels, channel, :previous) do
    channels
    |> Enum.reverse()
    |> Enum.find(&(channel_order(&1) < channel_order(channel)))
    |> then(&(&1 || List.last(channels)))
  end

  defp channel_order(channel), do: {String.downcase(channel.name), channel.id}
end
