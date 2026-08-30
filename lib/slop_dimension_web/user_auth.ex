defmodule SlopDimensionWeb.UserAuth do
  use SlopDimensionWeb, :verified_routes

  import Plug.Conn
  import Phoenix.Controller

  alias SlopDimension.Accounts
  alias SlopDimension.Accounts.Scope

  def fetch_current_scope_for_user(conn, _opts) do
    user = conn |> get_session(:user_token) |> Accounts.get_user_by_session_token()
    scope = Scope.put_user(conn.assigns.current_scope || %Scope{}, user)

    conn = assign(conn, :current_scope, scope)

    if user do
      conn
      |> put_session(:visitor_id, user.visitor_id)
      |> put_session(:nickname, user.nickname)
      |> assign(:visitor, %{conn.assigns.visitor | id: user.visitor_id, nickname: user.nickname})
    else
      conn
    end
  end

  def log_in_user(conn, user) do
    token = Accounts.generate_user_session_token(user)
    preserved = preserved_session(conn)

    conn
    |> renew_session(preserved)
    |> put_session(:user_token, token)
    |> put_session(:visitor_id, user.visitor_id)
    |> put_session(:nickname, user.nickname)
    |> redirect(to: get_session(conn, :user_return_to) || ~p"/")
  end

  def log_out_all(conn) do
    if token = get_session(conn, :user_token), do: Accounts.delete_user_session_token(token)
    if token = get_session(conn, :admin_token), do: Accounts.delete_admin_session_token(token)

    preserved = Map.take(preserved_session(conn), [:visitor_id, :nickname, :ip_hash])

    conn
    |> renew_session(preserved)
    |> delete_resp_cookie("_slop_dimension_web_admin_remember_me")
    |> redirect(to: ~p"/")
  end

  def require_authenticated_user(conn, _opts) do
    if conn.assigns.current_scope.user do
      conn
    else
      conn
      |> put_session(:user_return_to, current_path(conn))
      |> put_flash(:error, "Sign in with a verified email to create a channel.")
      |> redirect(to: ~p"/account")
      |> halt()
    end
  end

  defp preserved_session(conn) do
    [:visitor_id, :nickname, :ip_hash, :admin_token, :user_return_to]
    |> Enum.reduce(%{}, fn key, acc ->
      case get_session(conn, key) do
        nil -> acc
        value -> Map.put(acc, key, value)
      end
    end)
  end

  defp renew_session(conn, preserved) do
    delete_csrf_token()

    conn
    |> configure_session(renew: true)
    |> clear_session()
    |> then(fn conn ->
      Enum.reduce(preserved, conn, fn {key, value}, acc -> put_session(acc, key, value) end)
    end)
  end
end
