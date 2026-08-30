defmodule SlopDimensionWeb.UserLiveAuth do
  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView

  alias SlopDimension.Accounts
  alias SlopDimension.Accounts.Scope

  def on_mount(mode, _params, session, socket) when mode in [:mount, :require_user] do
    user = session["user_token"] && Accounts.get_user_by_session_token(session["user_token"])

    admin =
      case session["admin_token"] do
        nil ->
          nil

        token ->
          Accounts.get_admin_by_session_token(token)
          |> case do
            {admin, _inserted_at} -> admin
            nil -> nil
          end
      end

    socket = assign(socket, :current_scope, %Scope{user: user, admin: admin})

    if mode == :require_user and is_nil(user) do
      {:halt,
       socket
       |> put_flash(:error, "Sign in with a verified email to create a channel.")
       |> redirect(to: "/account")}
    else
      {:cont, socket}
    end
  end
end
