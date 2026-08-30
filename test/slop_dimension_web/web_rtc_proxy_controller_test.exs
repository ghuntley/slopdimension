defmodule SlopDimensionWeb.WebRTCProxyControllerTest do
  use SlopDimensionWeb.ConnCase, async: true

  test "does not proxy unknown channels", %{conn: conn} do
    conn = get(conn, "/media/webrtc/channels/not-a-channel/")
    assert response(conn, 404) == "Not found"
  end

  test "rejects unsafe WebRTC path components", %{conn: conn} do
    conn = get(conn, "/media/webrtc/channels/../secrets")
    assert conn.status in [400, 404]
  end
end
