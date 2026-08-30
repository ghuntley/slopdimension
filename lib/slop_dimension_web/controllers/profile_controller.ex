defmodule SlopDimensionWeb.ProfileController do
  use SlopDimensionWeb, :controller

  def edit(conn, _params) do
    form =
      Phoenix.Component.to_form(%{"nickname" => conn.assigns.visitor.nickname}, as: "profile")

    render(conn, :edit, form: form)
  end

  def update(conn, %{"profile" => %{"nickname" => nickname}}) do
    nickname = String.trim(nickname)

    if nickname != "" and String.length(nickname) <= 24 do
      conn
      |> put_session(:nickname, nickname)
      |> put_flash(:info, "Nickname updated.")
      |> redirect(to: ~p"/")
    else
      form =
        Phoenix.Component.to_form(%{"nickname" => nickname},
          as: "profile",
          errors: [nickname: {"must be 1–24 characters", []}]
        )

      conn |> put_status(:unprocessable_entity) |> render(:edit, form: form)
    end
  end
end
