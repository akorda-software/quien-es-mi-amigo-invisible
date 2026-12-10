defmodule QuienEsMiAmigoInvisibleWeb.SeoController do
  @moduledoc """
  `robots.txt` y `sitemap.xml` de cada dominio (español e inglés): cada uno
  anuncia su propio sitemap con sus páginas públicas y la alternativa en el
  otro idioma (`hreflang`).

  robots.txt no bloquea las páginas privadas que se comparten (grupos,
  enlaces de invitación): así los bots de vista previa (WhatsApp, X…)
  pueden leerlas. No se indexan porque llevan `noindex` (ver `Seo`).
  """

  use QuienEsMiAmigoInvisibleWeb, :controller

  alias QuienEsMiAmigoInvisibleWeb.Locale
  alias QuienEsMiAmigoInvisibleWeb.Seo

  def robots(conn, _params) do
    locale = locale(conn)

    body = """
    User-agent: *
    Allow: /
    Disallow: /auth/
    Disallow: /locale/
    Disallow: /dev/
    Disallow: /users/settings

    Sitemap: #{Locale.url_for(locale, "/sitemap.xml")}
    """

    conn
    |> put_resp_content_type("text/plain")
    |> send_resp(200, body)
  end

  def sitemap(conn, _params) do
    locale = locale(conn)

    urls =
      Enum.map_join(Seo.public_pages(), "\n", fn {page, _paths} ->
        alternates =
          Enum.map_join(Locale.known_locales(), "\n", fn lang ->
            ~s(    <xhtml:link rel="alternate" hreflang="#{lang}" href="#{Seo.url(page, lang)}"/>)
          end)

        """
          <url>
            <loc>#{Seo.url(page, locale)}</loc>
        #{alternates}
            <xhtml:link rel="alternate" hreflang="x-default" href="#{Seo.url(page, Locale.default_locale())}"/>
            <changefreq>#{changefreq(page)}</changefreq>
            <priority>#{priority(page)}</priority>
          </url>\
        """
      end)

    body = """
    <?xml version="1.0" encoding="UTF-8"?>
    <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml">
    #{urls}
    </urlset>
    """

    conn
    |> put_resp_content_type("application/xml")
    |> send_resp(200, body)
  end

  defp locale(conn), do: Locale.locale_for_host(conn.host) || Locale.default_locale()

  defp changefreq(:home), do: "weekly"
  defp changefreq(:quick_draw), do: "monthly"
  defp changefreq(_page), do: "yearly"

  defp priority(:home), do: "1.0"
  defp priority(:quick_draw), do: "0.8"
  defp priority(_page), do: "0.3"
end
