defmodule SlopDimension.Accounts do
  import Ecto.Query, warn: false

  alias Ecto.Multi
  alias SlopDimension.Accounts.{Admin, AdminToken, User, UserToken, VisitorIdentityLink}
  alias SlopDimension.Chat.Message
  alias SlopDimension.Media.MediaReaction
  alias SlopDimension.Moderation.AuditEvent
  alias SlopDimension.Repo

  @magic_link_minutes 15
  @user_session_days 14

  def change_user_email(user \\ %User{}, attrs \\ %{}), do: User.email_changeset(user, attrs)
  def change_user_nickname(%User{} = user, attrs \\ %{}), do: User.nickname_changeset(user, attrs)

  def get_user_by_email(email) when is_binary(email) do
    Repo.get_by(User, email: email |> String.trim() |> String.downcase())
  end

  def request_magic_link(email, url_fun) when is_binary(email) and is_function(url_fun, 1) do
    Repo.transaction(fn ->
      user = get_user_by_email(email) || create_pending_user!(email)
      raw = :crypto.strong_rand_bytes(32)

      token =
        Repo.insert!(%UserToken{
          user_id: user.id,
          token: UserToken.digest(raw),
          context: "magic",
          sent_to: user.email
        })

      {user, token, Base.url_encode64(raw, padding: false)}
    end)
    |> case do
      {:ok, {user, token, encoded}} ->
        case notifier().deliver_magic_link(user.email, url_fun.(encoded)) do
          :ok ->
            :ok

          {:error, _reason} ->
            Repo.delete(token)
            {:error, :delivery_failed}
        end

      {:error, _reason} ->
        {:error, :delivery_failed}
    end
  end

  def consume_magic_link(encoded, visitor) when is_binary(encoded) and is_map(visitor) do
    with {:ok, raw} <- Base.url_decode64(encoded, padding: false) do
      digest = UserToken.digest(raw)
      cutoff = DateTime.add(DateTime.utc_now(:second), -@magic_link_minutes, :minute)

      Repo.transaction(fn ->
        token =
          UserToken
          |> where([t], t.token == ^digest and t.context == "magic" and t.inserted_at > ^cutoff)
          |> lock("FOR UPDATE")
          |> Repo.one()

        if token do
          user = User |> where([u], u.id == ^token.user_id) |> lock("FOR UPDATE") |> Repo.one!()
          {user, affected_media_ids} = confirm_or_merge_user!(user, visitor)

          Repo.delete_all(
            from(t in UserToken, where: t.user_id == ^user.id and t.context == "magic")
          )

          {user, affected_media_ids}
        else
          Repo.rollback(:invalid_or_expired)
        end
      end)
      |> case do
        {:ok, {user, affected_media_ids}} ->
          broadcast_merged_reactions(affected_media_ids)
          {:ok, user}

        {:error, reason} ->
          {:error, reason}
      end
    else
      :error -> {:error, :invalid_or_expired}
    end
  end

  def generate_user_session_token(%User{} = user) do
    raw = :crypto.strong_rand_bytes(32)

    Repo.insert!(%UserToken{
      user_id: user.id,
      token: UserToken.digest(raw),
      context: "session"
    })

    Base.url_encode64(raw, padding: false)
  end

  def get_user_by_session_token(encoded) when is_binary(encoded) do
    with {:ok, raw} <- Base.url_decode64(encoded, padding: false) do
      cutoff = DateTime.add(DateTime.utc_now(:second), -@user_session_days, :day)

      UserToken
      |> join(:inner, [t], u in assoc(t, :user))
      |> where([t, _u], t.token == ^UserToken.digest(raw) and t.context == "session")
      |> where([t, u], t.inserted_at > ^cutoff and not is_nil(u.confirmed_at))
      |> select([_t, u], u)
      |> Repo.one()
    else
      :error -> nil
    end
  end

  def get_user_by_session_token(_token), do: nil

  def delete_user_session_token(encoded) when is_binary(encoded) do
    with {:ok, raw} <- Base.url_decode64(encoded, padding: false) do
      Repo.delete_all(
        from(t in UserToken, where: t.token == ^UserToken.digest(raw) and t.context == "session")
      )
    end

    :ok
  end

  def canonical_visitor_id(visitor_id) when is_binary(visitor_id) do
    case Repo.get_by(VisitorIdentityLink, visitor_id: visitor_id) do
      nil -> visitor_id
      link -> Repo.get!(User, link.user_id).visitor_id
    end
  end

  def identity_ids(visitor_id) when is_binary(visitor_id) do
    canonical = canonical_visitor_id(visitor_id)

    case Repo.get_by(User, visitor_id: canonical) do
      nil ->
        [visitor_id]

      user ->
        [
          canonical
          | Repo.all(
              from(l in VisitorIdentityLink, where: l.user_id == ^user.id, select: l.visitor_id)
            )
        ]
        |> Enum.uniq()
    end
  end

  def update_user_nickname(%User{} = user, attrs) do
    user |> User.nickname_changeset(attrs) |> Repo.update()
  end

  def merge_visitor_identity(%User{} = user, visitor) when is_map(visitor) do
    Repo.transaction(fn ->
      locked_user = User |> where([u], u.id == ^user.id) |> lock("FOR UPDATE") |> Repo.one!()
      confirm_or_merge_user!(locked_user, visitor)
    end)
    |> case do
      {:ok, {merged_user, affected_media_ids}} ->
        broadcast_merged_reactions(affected_media_ids)
        {:ok, merged_user}

      {:error, reason} ->
        {:error, reason}
    end
  end

  def list_admins, do: Admin |> order_by([a], asc: a.email) |> Repo.all()
  def get_admin!(id), do: Repo.get!(Admin, id)
  def get_admin_by_email(email) when is_binary(email), do: Repo.get_by(Admin, email: email)

  def get_admin_by_email_and_password(email, password)
      when is_binary(email) and is_binary(password) do
    admin = Repo.get_by(Admin, email: email, enabled: true)
    if Admin.valid_password?(admin, password), do: ensure_admin_user(admin)
  end

  def create_admin(attrs) do
    with {:ok, admin} <- %Admin{} |> Admin.registration_changeset(attrs) |> Repo.insert() do
      {:ok, ensure_admin_user(admin)}
    end
  end

  def ensure_admin_user(%Admin{user_id: user_id} = admin) when is_integer(user_id),
    do: Repo.preload(admin, :user)

  def ensure_admin_user(%Admin{} = admin) do
    user =
      get_user_by_email(admin.email) ||
        %User{
          nickname: "StudioAdmin-#{admin.id}",
          visitor_id: random_visitor_id(),
          confirmed_at: DateTime.utc_now(:second)
        }
        |> User.email_changeset(%{email: admin.email})
        |> Repo.insert!()
        |> tap(fn user ->
          Repo.insert!(%VisitorIdentityLink{user_id: user.id, visitor_id: user.visitor_id})
        end)

    user =
      if is_nil(user.confirmed_at) do
        visitor_id = user.visitor_id || random_visitor_id()
        nickname = user.nickname || "StudioAdmin-#{admin.id}"

        user
        |> Ecto.Changeset.change(
          confirmed_at: DateTime.utc_now(:second),
          visitor_id: visitor_id,
          nickname: nickname
        )
        |> Repo.update!()
        |> tap(fn confirmed ->
          Repo.insert!(%VisitorIdentityLink{user_id: confirmed.id, visitor_id: visitor_id},
            on_conflict: :nothing,
            conflict_target: :visitor_id
          )
        end)
      else
        user
      end

    admin |> Ecto.Changeset.change(user_id: user.id) |> Repo.update!() |> Repo.preload(:user)
  end

  def create_admin(%Admin{enabled: true} = actor, attrs) do
    Multi.new()
    |> Multi.insert(:admin, Admin.registration_changeset(%Admin{}, attrs))
    |> Multi.run(:audit, fn repo, %{admin: created} ->
      audit(repo, actor, "admin.created", created, "Created administrator")
    end)
    |> Repo.transaction()
    |> unwrap(:admin)
    |> case do
      {:ok, admin} -> {:ok, ensure_admin_user(admin)}
      error -> error
    end
  end

  def create_admin(%Admin{}, _attrs), do: {:error, :unauthorized}

  def set_admin_enabled(%Admin{enabled: true} = actor, %Admin{} = target, enabled)
      when is_boolean(enabled) do
    cond do
      actor.id == target.id and not enabled -> {:error, :cannot_disable_self}
      not enabled and enabled_admin_count() <= 1 -> {:error, :last_enabled_admin}
      true -> update_enabled(actor, target, enabled)
    end
  end

  def set_admin_enabled(%Admin{}, %Admin{}, _enabled), do: {:error, :unauthorized}

  def change_admin_password(admin, attrs \\ %{}), do: Admin.password_changeset(admin, attrs)

  def update_admin_password(admin, attrs) do
    admin
    |> Admin.password_changeset(attrs)
    |> update_admin_and_delete_all_tokens()
  end

  def generate_admin_session_token(admin) do
    admin = Repo.update!(Ecto.Changeset.change(admin, last_login_at: DateTime.utc_now(:second)))
    {token, admin_token} = AdminToken.build_session_token(admin)
    Repo.insert!(admin_token)
    token
  end

  def get_admin_by_session_token(token) do
    {:ok, query} = AdminToken.verify_session_token_query(token)
    query |> where([_token, admin], admin.enabled == true) |> Repo.one()
  end

  def delete_admin_session_token(token) do
    Repo.delete_all(from(AdminToken, where: [token: ^token, context: "session"]))
    :ok
  end

  def sudo_mode?(admin, minutes \\ -20)

  def sudo_mode?(%Admin{authenticated_at: ts}, minutes) when is_struct(ts, DateTime),
    do: DateTime.after?(ts, DateTime.utc_now() |> DateTime.add(minutes, :minute))

  def sudo_mode?(_admin, _minutes), do: false

  defp enabled_admin_count, do: Repo.aggregate(from(a in Admin, where: a.enabled), :count)

  defp update_enabled(actor, target, enabled) do
    Multi.new()
    |> Multi.update(:admin, Ecto.Changeset.change(target, enabled: enabled))
    |> Multi.run(:audit, fn repo, %{admin: updated} ->
      action = if enabled, do: "admin.enabled", else: "admin.disabled"
      audit(repo, actor, action, updated, "Admin status changed")
    end)
    |> Repo.transaction()
    |> unwrap(:admin)
  end

  defp update_admin_and_delete_all_tokens(changeset) do
    Repo.transact(fn ->
      with {:ok, admin} <- Repo.update(changeset) do
        tokens = Repo.all_by(AdminToken, admin_id: admin.id)
        Repo.delete_all(from(t in AdminToken, where: t.id in ^Enum.map(tokens, & &1.id)))
        {:ok, {admin, tokens}}
      end
    end)
  end

  defp audit(repo, actor, action, target, reason) do
    %AuditEvent{admin_id: actor.id}
    |> AuditEvent.changeset(%{
      action: action,
      target_type: "admin",
      target_id: to_string(target.id),
      reason: reason,
      metadata: %{"email" => target.email}
    })
    |> repo.insert()
  end

  defp unwrap({:ok, changes}, key), do: {:ok, Map.fetch!(changes, key)}
  defp unwrap({:error, _step, reason, _changes}, _key), do: {:error, reason}

  defp create_pending_user!(email) do
    case %User{} |> User.email_changeset(%{email: email}) |> Repo.insert() do
      {:ok, user} -> user
      {:error, changeset} -> Repo.rollback(changeset)
    end
  end

  defp confirm_or_merge_user!(%User{confirmed_at: nil} = user, visitor) do
    source = visitor.id

    case Repo.get_by(VisitorIdentityLink, visitor_id: source) do
      nil ->
        user
        |> Ecto.Changeset.change(
          confirmed_at: DateTime.utc_now(:second),
          visitor_id: source,
          nickname: visitor.nickname
        )
        |> Repo.update!()
        |> tap(fn confirmed ->
          Repo.insert!(%VisitorIdentityLink{user_id: confirmed.id, visitor_id: source})
        end)
        |> then(&{&1, []})

      %VisitorIdentityLink{user_id: linked_user_id} when linked_user_id != user.id ->
        canonical = random_visitor_id()

        user
        |> Ecto.Changeset.change(
          confirmed_at: DateTime.utc_now(:second),
          visitor_id: canonical,
          nickname: visitor.nickname
        )
        |> Repo.update!()
        |> tap(fn confirmed ->
          Repo.insert!(%VisitorIdentityLink{user_id: confirmed.id, visitor_id: canonical})
        end)
        |> then(&{&1, []})
    end
  end

  defp confirm_or_merge_user!(%User{} = user, visitor) do
    source = visitor.id

    case Repo.get_by(VisitorIdentityLink, visitor_id: source) do
      %VisitorIdentityLink{user_id: user_id} when user_id != user.id -> {user, []}
      %VisitorIdentityLink{} -> {user, []}
      nil -> merge_identity!(user, source)
    end
  end

  defp merge_identity!(user, source) do
    canonical = user.visitor_id

    Repo.update_all(from(m in Message, where: m.visitor_id == ^source),
      set: [visitor_id: canonical]
    )

    source_votes =
      Repo.all(from(r in MediaReaction, where: r.visitor_id == ^source, order_by: [asc: r.id]))

    source_votes
    |> Enum.each(fn source_vote ->
      case Repo.get_by(MediaReaction,
             message_media_id: source_vote.message_media_id,
             visitor_id: canonical
           ) do
        nil ->
          source_vote |> Ecto.Changeset.change(visitor_id: canonical) |> Repo.update!()

        target_vote ->
          winner = latest_vote(source_vote, target_vote)

          if winner.id == source_vote.id do
            target_vote |> Ecto.Changeset.change(kind: source_vote.kind) |> Repo.update!()
          end

          Repo.delete!(source_vote)
      end
    end)

    Repo.insert!(%VisitorIdentityLink{user_id: user.id, visitor_id: source})
    SlopDimension.Moderation.RateLimiter.merge_identity(source, canonical)
    {user, Enum.map(source_votes, & &1.message_media_id)}
  end

  defp broadcast_merged_reactions(media_ids) do
    from(m in SlopDimension.Media.MessageMedia,
      where: m.id in ^Enum.uniq(media_ids),
      select: m.channel_id,
      distinct: true
    )
    |> Repo.all()
    |> Enum.each(&SlopDimension.Media.broadcast_playback_snapshot/1)
  end

  defp latest_vote(left, right) do
    if {left.updated_at, left.id} > {right.updated_at, right.id}, do: left, else: right
  end

  defp random_visitor_id,
    do: :crypto.strong_rand_bytes(18) |> Base.url_encode64(padding: false)

  defp notifier,
    do: Application.fetch_env!(:slop_dimension, :user_notifier)
end
