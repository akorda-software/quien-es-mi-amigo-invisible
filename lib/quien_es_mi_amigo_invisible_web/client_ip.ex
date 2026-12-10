defmodule QuienEsMiAmigoInvisibleWeb.ClientIp do
  @moduledoc """
  IP del cliente para límites contra abusos (sorteo rápido), detrás de la
  cadena de proxies (p. ej. Cloudflare → proxy inverso → app).

  Orden: `cf-connecting-ip` (la pone Cloudflare), primera dirección válida
  de `x-forwarded-for` y, sin proxy, la del socket. Las cabeceras se
  podrían falsificar llegando al origen sin pasar por Cloudflare: es un
  límite preventivo, no una barrera de seguridad.

  Las IPv6 se agrupan por /64 (lo que suele tener una casa), para que no
  baste con cambiar de dirección dentro de la misma red.

  Nunca se guarda la IP: `key/1` devuelve una huella HMAC con la
  `secret_key_base` del endpoint.

  `session/1` es el `:session` del `live_session` público: pasa la IP a
  las LiveViews firmada dentro de la página, así que no se puede cambiar
  desde el navegador.
  """

  import Plug.Conn, only: [get_req_header: 2]

  @doc "Sesión extra para las LiveViews: `%{\"client_ip\" => ip}`."
  def session(conn), do: %{"client_ip" => from_conn(conn)}

  @doc "IP del cliente como texto."
  def from_conn(conn) do
    header_ip(conn, "cf-connecting-ip") || forwarded_ip(conn) || format(conn.remote_ip)
  end

  @doc "Huella de la IP (red /64 en IPv6) para contar sin guardar la IP."
  def key(nil), do: nil

  def key(ip) when is_binary(ip) do
    secret = QuienEsMiAmigoInvisibleWeb.Endpoint.config(:secret_key_base)
    :crypto.mac(:hmac, :sha256, secret, "quick-draw-ip:" <> network(ip))
  end

  defp header_ip(conn, header) do
    conn |> get_req_header(header) |> List.first() |> parse()
  end

  defp forwarded_ip(conn) do
    conn
    |> get_req_header("x-forwarded-for")
    |> Enum.flat_map(&String.split(&1, ","))
    |> Enum.find_value(&parse/1)
  end

  defp parse(nil), do: nil

  defp parse(value) do
    case value |> String.trim() |> String.to_charlist() |> :inet.parse_address() do
      {:ok, address} -> format(address)
      {:error, _} -> nil
    end
  end

  defp format({0, 0, 0, 0, 0, 0xFFFF, high, low}),
    do: format({div(high, 256), rem(high, 256), div(low, 256), rem(low, 256)})

  defp format(address) when is_tuple(address), do: address |> :inet.ntoa() |> to_string()
  defp format(_address), do: nil

  defp network(ip) do
    case :inet.parse_address(String.to_charlist(ip)) do
      {:ok, {a, b, c, d, _, _, _, _}} ->
        "v6:" <> Enum.map_join([a, b, c, d], ":", &Integer.to_string(&1, 16))

      _ ->
        ip
    end
  end
end
