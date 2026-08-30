defmodule SlopDimension.DataCase do
  @moduledoc """
  This module defines the setup for tests requiring
  access to the application's data layer.

  You may define functions here to be used as helpers in
  your tests.

  Finally, if the test case interacts with the database,
  we enable the SQL sandbox, so changes done to the database
  are reverted at the end of every test. If you are using
  PostgreSQL, you can even run database tests asynchronously
  by setting `use SlopDimension.DataCase, async: true`, although
  this option is not recommended for other databases.
  """

  use ExUnit.CaseTemplate

  using do
    quote do
      alias SlopDimension.Repo

      import Ecto
      import Ecto.Changeset
      import Ecto.Query
      import SlopDimension.DataCase
    end
  end

  setup tags do
    SlopDimension.DataCase.setup_sandbox(tags)
    :ok
  end

  @doc """
  Sets up the sandbox based on the test tags.
  """
  def setup_sandbox(tags) do
    :ok = SlopDimension.Moderation.RateLimiter.reset()
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(SlopDimension.Repo, shared: not tags[:async])
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)
  end

  @doc """
  A helper that transforms changeset errors into a map of messages.

      assert {:error, changeset} = Accounts.create_user(%{password: "short"})
      assert "password is too short" in errors_on(changeset).password
      assert %{password: ["password is too short"]} = errors_on(changeset)

  """
  def errors_on(changeset) do
    Ecto.Changeset.traverse_errors(changeset, fn {message, opts} ->
      Regex.replace(~r"%{(\w+)}", message, fn _, key ->
        opts |> Keyword.get(String.to_existing_atom(key), key) |> to_string()
      end)
    end)
  end

  def user_scope do
    unique = System.unique_integer([:positive])
    visitor_id = :crypto.strong_rand_bytes(18) |> Base.url_encode64(padding: false)

    user =
      %SlopDimension.Accounts.User{
        email: "user-#{unique}@example.com",
        nickname: "TestViewer",
        visitor_id: visitor_id,
        confirmed_at: DateTime.utc_now(:second)
      }
      |> SlopDimension.Repo.insert!()

    SlopDimension.Repo.insert!(%SlopDimension.Accounts.VisitorIdentityLink{
      user_id: user.id,
      visitor_id: visitor_id
    })

    SlopDimension.Accounts.Scope.for_user(user)
  end
end
