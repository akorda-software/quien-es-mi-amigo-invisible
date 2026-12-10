defmodule QuienEsMiAmigoInvisibleWeb.Locale do
  @moduledoc """
  Locale por dominio: el host de la petición decide el idioma de la app.

      amigoinvisible.akorda.es → "es"
      secretsanta.akorda.es       → "en"

  Los hosts se configuran en `config :quien_es_mi_amigo_invisible,
  :web_hosts` (claves `:es` y `:en`). En producción las lee `runtime.exs`
  de las variables `ES_HOST`/`EN_HOST`; en dev/test son `localhost` y
  `en.localhost`. Un host desconocido (IP del contenedor, `localhost`
  en prod...) cae en el locale por defecto (`"es"`): nunca se redirige,
  el idioma lo decide la puerta de entrada.

  Este módulo actúa en los tres sitios donde hace falta fijar el locale:

    * plug en el pipeline `:browser` (controllers y render estático de
      LiveView): hace `Gettext.put_locale/2`, asigna `@locale` y lo
      persiste en la sesión;
    * hook `on_mount` para cada `live_session` del router: el proceso de
      la LiveView conectada no hereda el locale del conn, así que se
      restaura desde la sesión;
    * helpers de URL cruzada (`url_for/2`, `other_locale/1`) para saltar
      de un dominio al otro conservando la ruta (selector de idioma) y
      para generar enlaces de email en el idioma del destinatario.
  """

  import Plug.Conn

  @default_locale "es"
  @known_locales ~w(es en)

  # --------------------------------------------------------------------
  # Configuración
  # --------------------------------------------------------------------

  def default_locale, do: @default_locale

  @doc "Locales soportados por la app."
  def known_locales, do: @known_locales

  defp web_hosts do
    Application.fetch_env!(:quien_es_mi_amigo_invisible, :web_hosts)
  end

  @doc """
  Host público configurado para un locale.

      iex> QuienEsMiAmigoInvisibleWeb.Locale.host_for("en")
      "secretsanta.akorda.es"
  """
  def host_for(locale) when locale in @known_locales do
    Keyword.fetch!(web_hosts(), String.to_existing_atom(locale))
  end

  @doc """
  Locale configurado para un host concreto (`nil` si no coincide con
  ningún dominio conocido).
  """
  def locale_for_host(host) when is_binary(host) do
    cond do
      host == Keyword.get(web_hosts(), :en) -> "en"
      host == Keyword.get(web_hosts(), :es) -> "es"
      true -> nil
    end
  end

  @doc "El locale contrario (`\"es\"` ↔ `\"en\"`)."
  def other_locale("es"), do: "en"
  def other_locale("en"), do: "es"

  @doc """
  URL absoluta de `path` (ruta o `%URI{}` de `~p`) en el dominio de
  `locale`. Es la base para los enlaces de emails y para el selector de
  idioma:

      Locale.url_for("en", "/groups/" <> group_id)
      #=> "https://secretsanta.akorda.es/groups/abc"
  """
  def url_for(locale, path) when locale in @known_locales do
    url = QuienEsMiAmigoInvisibleWeb.Endpoint.config(:url)
    scheme = Keyword.get(url, :scheme, "https")
    port = Keyword.get(url, :port, 443)

    port_part = if port in [80, 443], do: "", else: ":#{port}"

    "#{scheme}://#{host_for(locale)}#{port_part}#{path}"
  end

  # --------------------------------------------------------------------
  # Plug (pipeline :browser)
  # --------------------------------------------------------------------

  @doc """
  Fija el locale del proceso a partir del host, lo asigna como `@locale`
  y lo guarda en la sesión para que las LiveViews conectadas puedan
  restaurarlo en su `on_mount`.
  """
  def init(opts), do: opts

  def call(conn, _opts) do
    locale = locale_for_host(conn.host) || @default_locale
    Gettext.put_locale(QuienEsMiAmigoInvisibleWeb.Gettext, locale)

    conn
    |> fetch_session()
    |> maybe_put_session_locale(locale)
    |> assign(:locale, locale)
    |> assign(:current_path, current_path(conn))
  end

  defp maybe_put_session_locale(conn, locale) do
    if get_session(conn, :locale) == locale do
      conn
    else
      put_session(conn, :locale, locale)
    end
  end

  defp current_path(conn) do
    if conn.query_string == "" do
      conn.request_path
    else
      conn.request_path <> "?" <> conn.query_string
    end
  end

  # --------------------------------------------------------------------
  # LiveView on_mount
  # --------------------------------------------------------------------

  @doc """
  `on_mount` que restaura el locale de la sesión en el proceso de la
  LiveView y lo asigna como `@locale` para el render conectado.
  """
  def on_mount(:set_locale, _params, session, socket) do
    locale = valid_locale(session["locale"]) || @default_locale
    Gettext.put_locale(QuienEsMiAmigoInvisibleWeb.Gettext, locale)

    {:cont, Phoenix.Component.assign(socket, :locale, locale)}
  end

  @doc "Valida que `locale` esté soportado (devuelve `nil` si no)."
  def valid_locale(locale) when locale in @known_locales, do: locale
  def valid_locale(_other), do: nil
end
