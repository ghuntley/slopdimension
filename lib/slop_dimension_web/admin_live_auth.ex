defmodule SlopDimensionWeb.AdminLiveAuth do
  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView

  alias SlopDimension.Accounts
  alias SlopDimension.Accounts.Scope

  def on_mount(:require_admin, _params, session, socket) do
    admin =
      case session["admin_token"] do
        nil ->
          nil

        token ->
          Accounts.get_admin_by_session_token(token)
          |> then(fn result -> result && elem(result, 0) end)
      end

    if admin do
      {:cont, assign(socket, :current_scope, Scope.for_admin(admin))}
    else
      {:halt,
       socket
       |> put_flash(:error, "You must log in to access this page.")
       |> redirect(to: "/admin/login")}
    end
  end
end
