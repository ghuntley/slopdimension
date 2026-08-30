defmodule SlopDimensionWeb.PageController do
  use SlopDimensionWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
