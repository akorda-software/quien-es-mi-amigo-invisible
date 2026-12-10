defmodule QuienEsMiAmigoInvisibleWeb.ClientIpTest do
  use ExUnit.Case, async: true

  import Plug.Test, only: [conn: 2]
  import Plug.Conn, only: [put_req_header: 3]

  alias QuienEsMiAmigoInvisibleWeb.ClientIp

  defp request(headers \\ [], remote_ip \\ {10, 0, 0, 1}) do
    Enum.reduce(headers, %{conn(:get, "/") | remote_ip: remote_ip}, fn {k, v}, conn ->
      put_req_header(conn, k, v)
    end)
  end

  test "prefiere la IP que pone Cloudflare" do
    conn = request([{"cf-connecting-ip", "203.0.113.7"}, {"x-forwarded-for", "198.51.100.1"}])
    assert ClientIp.from_conn(conn) == "203.0.113.7"
  end

  test "si no, la primera válida de x-forwarded-for" do
    conn = request([{"x-forwarded-for", "basura, 198.51.100.1, 10.0.0.2"}])
    assert ClientIp.from_conn(conn) == "198.51.100.1"
  end

  test "una IPv4 escrita como IPv6 cuenta como IPv4" do
    conn = request([{"cf-connecting-ip", "::ffff:203.0.113.7"}])
    assert ClientIp.from_conn(conn) == "203.0.113.7"

    assert ClientIp.from_conn(request([], {0, 0, 0, 0, 0, 0xFFFF, 0xCB00, 0x7109})) ==
             "203.0.113.9"
  end

  test "sin proxy, la del socket" do
    assert ClientIp.from_conn(request()) == "10.0.0.1"
    assert ClientIp.session(request()) == %{"client_ip" => "10.0.0.1"}
  end

  test "la huella no es la IP y agrupa IPv6 por /64" do
    key = ClientIp.key("203.0.113.7")
    assert is_binary(key) and byte_size(key) == 32
    refute key =~ "203.0.113.7"
    assert key == ClientIp.key("203.0.113.7")
    refute key == ClientIp.key("203.0.113.8")

    assert ClientIp.key("2001:db8:1:2::1") == ClientIp.key("2001:db8:1:2:ffff::9")
    refute ClientIp.key("2001:db8:1:2::1") == ClientIp.key("2001:db8:1:3::1")
    assert ClientIp.key(nil) == nil
  end
end
