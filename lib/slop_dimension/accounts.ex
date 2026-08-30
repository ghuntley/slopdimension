defmodule SlopDimension.Accounts do
  import Ecto.Query, warn: false

  alias Ecto.Multi
  alias SlopDimension.Accounts.{Admin, AdminToken}
  alias SlopDimension.Moderation.AuditEvent
  alias SlopDimension.Repo

  def list_admins, do: Admin |> order_by([a], asc: a.email) |> Repo.all()
  def get_admin!(id), do: Repo.get!(Admin, id)
  def get_admin_by_email(email) when is_binary(email), do: Repo.get_by(Admin, email: email)

  def get_admin_by_email_and_password(email, password)
      when is_binary(email) and is_binary(password) do
    admin = Repo.get_by(Admin, email: email, enabled: true)
    if Admin.valid_password?(admin, password), do: admin
  end

  def create_admin(attrs), do: %Admin{} |> Admin.registration_changeset(attrs) |> Repo.insert()

  def create_admin(%Admin{enabled: true} = actor, attrs) do
    Multi.new()
    |> Multi.insert(:admin, Admin.registration_changeset(%Admin{}, attrs))
    |> Multi.run(:audit, fn repo, %{admin: created} ->
      audit(repo, actor, "admin.created", created, "Created administrator")
    end)
    |> Repo.transaction()
    |> unwrap(:admin)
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
end
