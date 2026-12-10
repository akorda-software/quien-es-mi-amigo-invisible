defmodule QuienEsMiAmigoInvisibleWeb.SslRedirect do
  @moduledoc """
  Redirect HTTP→HTTPS decidido en runtime.

  Sustituye al `force_ssl:` de compile-time del endpoint: una misma imagen
  sirve para despliegues con TLS directo ante la app (redirect activo) y
  para cadenas de proxies que terminan TLS antes y hablan HTTP a la app
  (redirect desactivado, porque proxies intermedios como Traefik en un
  listener :80 sobrescriben `x-forwarded-proto` y el redirect entraría en
  bucle). La clave de configuración es `:ssl_redirect?` (runtime.exs).
  """

  @behaviour Plug

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    if enabled?() and not local_host?(conn) do
      Plug.SSL.call(conn, Plug.SSL.init(rewrite_on: [:x_forwarded_proto]))
    else
      conn
    end
  end

  defp enabled? do
    Application.get_env(:quien_es_mi_amigo_invisible, :ssl_redirect?, false)
  end

  # hosts locales de desarrollo (tests, mix phx.server): no redirigir
  defp local_host?(conn), do: conn.host in ["localhost", "127.0.0.1"]
end
