defmodule SlopDimensionWeb.ProfileControllerTest do
  use SlopDimensionWeb.ConnCase, async: true

  test "nickname persists in the signed session", %{conn: conn} do
    conn = put(conn, ~p"/profile", %{"profile" => %{"nickname" => "QuietOtter"}})
    assert redirected_to(conn) == ~p"/"
    assert get_session(conn, :nickname) == "QuietOtter"
  end

  test "invalid nicknames are rejected", %{conn: conn} do
    conn = put(conn, ~p"/profile", %{"profile" => %{"nickname" => String.duplicate("x", 25)}})
    assert html_response(conn, 422) =~ "must be 1–24 characters"
  end
end
