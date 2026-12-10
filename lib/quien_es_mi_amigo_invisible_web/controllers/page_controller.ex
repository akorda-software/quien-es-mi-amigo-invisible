defmodule QuienEsMiAmigoInvisibleWeb.PageController do
  use QuienEsMiAmigoInvisibleWeb, :controller

  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisibleWeb.Locale
  alias QuienEsMiAmigoInvisibleWeb.Seo

  # Contador de chats de la cabecera en las páginas estáticas (en las
  # LiveViews lo pone InboxNotifier y se actualiza en vivo).
  plug :assign_inbox_unread

  defp assign_inbox_unread(conn, _opts) do
    case conn.assigns[:current_scope] do
      %{user: %{}} = scope -> assign(conn, :inbox_unread, Groups.count_unread_messages(scope))
      _ -> conn
    end
  end

  def home(conn, _params), do: render_public(conn, :home)
  def privacy(conn, _params), do: render_public(conn, :privacy)
  def terms(conn, _params), do: render_public(conn, :terms)

  # Páginas públicas: indexables, con su título y metadatos SEO/redes
  # (ver QuienEsMiAmigoInvisibleWeb.Seo).
  defp render_public(conn, page) do
    render(conn, page, seo_page: page, page_title: Seo.title(page, conn.assigns.locale))
  end

  @doc """
  Manifest de la web instalable, en el idioma del dominio. En iPhone las
  notificaciones del navegador solo funcionan con la web añadida a la
  pantalla de inicio, y para eso hace falta el manifest.
  """
  def manifest(conn, _params) do
    locale = Locale.locale_for_host(conn.host) || Locale.default_locale()

    {name, short_name} =
      Gettext.with_locale(QuienEsMiAmigoInvisibleWeb.Gettext, locale, fn ->
        {gettext("Quién es mi amigo invisible"), gettext("Amigo invisible")}
      end)

    manifest = %{
      name: name,
      short_name: short_name,
      lang: locale,
      start_url: "/dashboard",
      scope: "/",
      display: "standalone",
      background_color: "#131210",
      theme_color: "#131210",
      icons: [
        %{src: "/images/icon-192.png", sizes: "192x192", type: "image/png"},
        %{src: "/images/icon-512.png", sizes: "512x512", type: "image/png"}
      ]
    }

    conn
    |> put_resp_content_type("application/manifest+json")
    |> send_resp(200, JSON.encode!(manifest))
  end
end
