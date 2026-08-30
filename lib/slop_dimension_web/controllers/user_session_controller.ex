defmodule SlopDimensionWeb.UserSessionController do
  use SlopDimensionWeb, :controller

  alias SlopDimension.Accounts
  alias SlopDimensionWeb.UserAuth

  def new(conn, _params) do
    render(conn, :new, form: Phoenix.Component.to_form(%{"email" => ""}, as: :account))
  end

  def create(conn, %{"account" => %{"email" => email}}) do
    email_key =
      :crypto.mac(
        :hmac,
        :sha256,
        Application.fetch_env!(:slop_dimension, :ip_hash_secret),
        email |> String.trim() |> String.downcase()
      )
      |> Base.url_encode64(padding: false)

    result =
      with :ok <- SlopDimension.Moderation.allow_action(conn.assigns.visitor.id, :auth_email),
           :ok <- SlopDimension.Moderation.allow_action("email:#{email_key}", :auth_email) do
        Accounts.request_magic_link(email, fn token ->
          url(~p"/account/magic/#{token}")
        end)
      end

    message =
      if result == :ok,
        do: "Check your email for a private sign-in link.",
        else: "We could not send a sign-in link. Please try again."

    conn
    |> put_flash(if(result == :ok, do: :info, else: :error), message)
    |> redirect(to: ~p"/account")
  end

  def confirm(conn, %{"token" => token}) do
    case Accounts.consume_magic_link(token, conn.assigns.visitor) do
      {:ok, user} ->
        conn |> put_flash(:info, "Your account is ready.") |> UserAuth.log_in_user(user)

      {:error, _reason} ->
        conn
        |> put_flash(:error, "That sign-in link is invalid or expired.")
        |> redirect(to: ~p"/account")
    end
  end

  def delete(conn, _params), do: UserAuth.log_out_all(conn)
end
