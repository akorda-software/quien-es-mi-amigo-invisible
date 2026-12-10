defmodule QuienEsMiAmigoInvisibleWeb.SeoTest do
  @moduledoc """
  SEO y vista previa al compartir: metadatos por idioma y dominio, páginas
  privadas sin indexar, robots.txt y sitemap.xml de cada dominio.
  """

  use QuienEsMiAmigoInvisibleWeb.ConnCase, async: true

  alias QuienEsMiAmigoInvisibleWeb.Locale

  defp doc(conn, path), do: conn |> get(path) |> html_response(200) |> LazyHTML.from_document()

  defp attr(doc, selector, name) do
    doc |> LazyHTML.query(selector) |> LazyHTML.attribute(name) |> List.first()
  end

  defp en(conn), do: %{conn | host: "en.localhost"}

  test "portada en español: canonical, hreflang, redes y datos estructurados", %{conn: conn} do
    doc = doc(conn, ~p"/")

    assert attr(doc, ~s(meta[name="robots"]), "content") =~ "index, follow"
    assert attr(doc, ~s(link[rel="canonical"]), "href") =~ ~r{//localhost[:/]}
    assert attr(doc, ~s(link[hreflang="en"]), "href") =~ "en.localhost"
    assert attr(doc, ~s(link[hreflang="x-default"]), "href") =~ ~r{//localhost[:/]}
    assert attr(doc, ~s(meta[name="description"]), "content") =~ "amigo invisible"
    assert attr(doc, ~s(meta[property="og:image"]), "content") =~ "/images/og-es.png"
    assert attr(doc, ~s(meta[property="og:locale"]), "content") == "es_ES"
    assert attr(doc, ~s(meta[name="twitter:card"]), "content") == "summary_large_image"
    assert doc |> LazyHTML.query("title") |> LazyHTML.text() =~ "Amigo invisible online"

    [json] =
      doc |> LazyHTML.query(~s(script[type="application/ld+json"])) |> Enum.map(&LazyHTML.text/1)

    types = json |> JSON.decode!() |> Enum.map(& &1["@type"])
    assert types == ["WebApplication", "WebSite", "FAQPage"]

    # Las preguntas marcadas son las que se ven en la página.
    faq = json |> JSON.decode!() |> List.last() |> Map.fetch!("mainEntity")
    visible = doc |> LazyHTML.query("#landing-faq summary") |> Enum.map(&LazyHTML.text/1)
    assert Enum.map(faq, & &1["name"]) == Enum.map(visible, &String.trim/1)
  end

  test "portada en inglés: su dominio, su imagen y su idioma", %{conn: conn} do
    doc = doc(en(conn), ~p"/")

    assert attr(doc, ~s(link[rel="canonical"]), "href") =~ "en.localhost"
    assert attr(doc, ~s(meta[property="og:image"]), "content") =~ "/images/og-en.png"
    assert attr(doc, ~s(meta[property="og:locale"]), "content") == "en_US"
    assert attr(doc, ~s(meta[property="og:title"]), "content") =~ "Secret Santa"
    assert attr(doc, ~s(meta[name="keywords"]), "content") =~ "secret santa generator"
  end

  test "privacidad y términos: indexables con su ruta en cada idioma", %{conn: conn} do
    doc = doc(conn, "/privacidad")
    assert attr(doc, ~s(link[hreflang="en"]), "href") == Locale.url_for("en", "/privacy")
    assert attr(doc, ~s(meta[name="robots"]), "content") =~ "index"

    doc = doc(en(conn), "/terms")
    assert attr(doc, ~s(link[rel="canonical"]), "href") =~ "/terms"
    assert attr(doc, ~s(link[hreflang="es"]), "href") =~ "/terminos"
  end

  test "las páginas privadas no se indexan pero sí tienen vista previa", %{conn: conn} do
    doc = doc(conn, ~p"/users/log-in")

    assert attr(doc, ~s(meta[name="robots"]), "content") == "noindex, nofollow"
    assert doc |> LazyHTML.query(~s(link[rel="canonical"])) |> Enum.count() == 0
    assert attr(doc, ~s(meta[property="og:image"]), "content") =~ "/images/og-es.png"
  end

  test "robots.txt y sitemap.xml de cada dominio", %{conn: conn} do
    robots = conn |> get("/robots.txt") |> response(200)
    assert robots =~ "Sitemap: " <> Locale.url_for("es", "/sitemap.xml")
    refute robots =~ "Disallow: /groups"

    sitemap = en(conn) |> get("/sitemap.xml") |> response(200)
    assert sitemap =~ "<loc>#{Locale.url_for("en", "/")}</loc>"
    assert sitemap =~ ~s(hreflang="es" href="#{Locale.url_for("es", "/privacidad")}")
  end

  test "las etiquetas salen limpias, sin atributos de LiveView (WhatsApp las ignoraba)", %{
    conn: conn
  } do
    html = conn |> get(~p"/") |> html_response(200)

    refute html =~ ~r/<meta phx-r/
    refute html =~ ~r/<link phx-r/
    assert html =~ ~s(<meta property="og:image")
  end
end
