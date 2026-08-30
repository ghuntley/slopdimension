defmodule SlopDimensionWeb.VisitorIdentity do
  import Plug.Conn

  @adjectives ~w(Amber Bold Cosmic Dusty Electric Fuzzy Lunar Mossy Quiet Solar)
  @nouns ~w(Axolotl Badger Comet Gecko Heron Moth Otter Raven Toad Wolf)

  def init(opts), do: opts

  def call(conn, _opts) do
    visitor_id = get_session(conn, :visitor_id) || random_id()
    nickname = get_session(conn, :nickname) || generated_nickname(visitor_id)
    ip_hash = SlopDimension.Moderation.hash_ip(conn.remote_ip)

    conn
    |> put_session(:visitor_id, visitor_id)
    |> put_session(:nickname, nickname)
    |> put_session(:ip_hash, ip_hash)
    |> assign(:visitor, %{id: visitor_id, nickname: nickname, ip_hash: ip_hash})
  end

  def generated_nickname(id) do
    <<a, n, suffix::binary-size(2), _::binary>> = Base.url_decode64!(id, padding: false)
    adjective = Enum.at(@adjectives, rem(a, length(@adjectives)))
    noun = Enum.at(@nouns, rem(n, length(@nouns)))
    "#{adjective}#{noun}-#{Base.encode16(suffix)}"
  end

  defp random_id, do: :crypto.strong_rand_bytes(18) |> Base.url_encode64(padding: false)
end
