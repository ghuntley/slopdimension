defmodule SlopDimensionWeb.AdminSessionController do
  use SlopDimensionWeb, :controller

  alias SlopDimension.Accounts
  alias SlopDimensionWeb.AdminAuth

  def new(conn, _params) do
    render(conn, :new, form: Phoenix.Component.to_form(%{"email" => ""}, as: "admin"))
  end

  def create(conn, %{"admin" => %{"email" => email, "password" => password} = params}) do
    if admin = Accounts.get_admin_by_email_and_password(email, password) do
      conn |> put_flash(:info, "Welcome back.") |> AdminAuth.log_in_admin(admin, params)
    else
      form = Phoenix.Component.to_form(%{"email" => email}, as: "admin")
      conn |> put_flash(:error, "Invalid email or password") |> render(:new, form: form)
    end
  end

  def delete(conn, _params) do
    conn |> put_flash(:info, "Logged out successfully.") |> AdminAuth.log_out_admin()
  end
end
