defmodule SlopDimension.Release do
  @moduledoc "Operator entry points for release administration."

  alias SlopDimension.{Accounts, Repo}

  def create_admin(email, password) do
    with_repo(fn -> Accounts.create_admin(%{"email" => email, "password" => password}) end)
  end

  def reset_admin_password(email, password) do
    with_repo(fn ->
      case Accounts.get_admin_by_email(email) do
        nil -> {:error, :not_found}
        admin -> Accounts.update_admin_password(admin, %{"password" => password})
      end
    end)
  end

  defp with_repo(fun) do
    Application.ensure_all_started(:ssl)

    case Repo.start_link(pool_size: 1) do
      {:ok, _pid} -> :ok
      {:error, {:already_started, _pid}} -> :ok
    end

    fun.()
  end
end
