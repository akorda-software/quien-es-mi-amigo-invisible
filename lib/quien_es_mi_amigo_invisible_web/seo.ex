defmodule QuienEsMiAmigoInvisibleWeb.Seo do
  @moduledoc """
  SEO y vista previa al compartir (WhatsApp, X/Twitter, Facebook…), en el
  idioma y el dominio de cada página.

  Solo las páginas públicas se indexan (`@public`: portada, sorteo rápido,
  privacidad y términos, cada una con su ruta por idioma). El resto (paneles, grupos,
  chats, acceso, enlaces de invitación) lleva `noindex`, pero sigue
  teniendo vista previa bonita al compartir el enlace.

  Cada página pública declara:
    * `canonical` a su propio dominio y alternativas `hreflang` es/en (más
      `x-default`), para que Google no las trate como duplicadas;
    * título, descripción y palabras clave del idioma;
    * Open Graph y Twitter Card con imagen propia por idioma (1200×630);
    * en la portada, datos estructurados (JSON-LD): la app web, el sitio y
      las preguntas frecuentes visibles en la página.
  """

  use Gettext, backend: QuienEsMiAmigoInvisibleWeb.Gettext

  alias QuienEsMiAmigoInvisibleWeb.Locale

  @public %{
    home: %{"es" => "/", "en" => "/"},
    quick_draw: %{"es" => "/sorteo-rapido", "en" => "/quick-draw"},
    privacy: %{"es" => "/privacidad", "en" => "/privacy"},
    terms: %{"es" => "/terminos", "en" => "/terms"}
  }

  @og_image_size {1200, 630}

  @doc "Páginas públicas (indexables) y su ruta en cada idioma."
  def public_pages, do: @public

  @doc "Ruta de una página pública en un idioma."
  def path(page, locale), do: @public |> Map.fetch!(page) |> Map.fetch!(locale)

  @doc "URL absoluta de una página pública en un idioma (su dominio)."
  def url(page, locale), do: Locale.url_for(locale, path(page, locale))

  @doc "Nombre de la app en un idioma."
  def app_name(locale), do: with_locale(locale, fn -> gettext("Quién es mi amigo invisible") end)

  @doc "Título completo de una página pública (para `<title>` y las redes)."
  def title(:home, locale) do
    with_locale(locale, fn ->
      gettext("Amigo invisible online gratis: sorteo y chat anónimo") <>
        " | " <> gettext("Quién es mi amigo invisible")
    end)
  end

  def title(:quick_draw, locale) do
    with_locale(locale, fn ->
      gettext("Sorteo rápido de amigo invisible sin registro ni email") <>
        " | " <> gettext("Quién es mi amigo invisible")
    end)
  end

  def title(:privacy, locale),
    do: with_locale(locale, fn -> gettext("Privacidad") <> " | " <> app_name(locale) end)

  def title(:terms, locale),
    do: with_locale(locale, fn -> gettext("Términos de uso") <> " | " <> app_name(locale) end)

  @doc "Descripción (unos 150 caracteres: lo que Google muestra)."
  def description(page, locale) do
    with_locale(locale, fn ->
      case page do
        :home ->
          gettext(
            "Organiza tu amigo invisible online y gratis: invita por email o con un enlace, sortea con exclusiones y chatea en secreto para acertar con el regalo."
          )

        :quick_draw ->
          gettext(
            "Haz el sorteo del amigo invisible en un minuto, sin cuentas ni emails: escribe los nombres, comparte el enlace por WhatsApp y cada uno descubre a quién regala."
          )

        :privacy ->
          gettext(
            "Qué datos guarda Quién es mi amigo invisible, para qué y cómo protegemos los chats y las wishlists."
          )

        :terms ->
          gettext(
            "Condiciones de uso de Quién es mi amigo invisible, el sorteo de amigo invisible online."
          )

        _other ->
          gettext(
            "Organiza tu amigo invisible online y gratis: invita por email o con un enlace, sortea con exclusiones y chatea en secreto para acertar con el regalo."
          )
      end
    end)
  end

  defp keywords(locale) do
    with_locale(locale, fn ->
      gettext(
        "amigo invisible, amigo invisible online, sorteo amigo invisible, amigo invisible gratis, generador de amigo invisible, amigo secreto, amigo secreto online, sorteo de regalos, regalos de navidad, amigo invisible por whatsapp, amigo invisible por email, amigo invisible con exclusiones, amigo invisible empresa, amigo invisible familia, amigo invisible anónimo"
      )
    end)
  end

  @doc """
  Valores de las etiquetas del `<head>` para el layout raíz: robots,
  canonical/hreflang (solo públicas), Open Graph, Twitter y, en la
  portada, JSON-LD.

  Las etiquetas se escriben directamente en `root.html.heex`, no desde un
  componente: los componentes añaden `phx-r` a sus etiquetas raíz
  (`<meta phx-r property=…>`) y el lector de vistas previas de WhatsApp
  entonces las ignora (enseñaba solo el `<title>`, sin imagen).

  De `assigns` usa `:locale`, `:seo_page` (`:home`, `:privacy`, `:terms`
  o `nil`: privada, `noindex`) y `:share_*` (vista previa propia de una
  página privada al compartirla: título, texto, URL, imagen).
  """
  def meta(assigns) do
    locale = assigns[:locale] || Locale.default_locale()
    page = if Map.has_key?(@public, assigns[:seo_page]), do: assigns[:seo_page]
    {width, height} = @og_image_size

    %{
      public?: page != nil,
      page: page,
      robots: if(page, do: "index, follow, max-image-preview:large", else: "noindex, nofollow"),
      name: app_name(locale),
      title: assigns[:share_title] || title(page || :home, locale),
      description: assigns[:share_description] || description(page || :home, locale),
      keywords: page == :home && keywords(locale),
      url: assigns[:share_url] || url(page || :home, locale),
      alternates: if(page, do: Enum.map(Locale.known_locales(), &{&1, url(page, &1)}), else: []),
      default_url: page && url(page, Locale.default_locale()),
      image: assigns[:share_image] || Locale.url_for(locale, "/images/og-#{locale}.png"),
      image_alt: assigns[:share_image_alt] || image_alt(locale),
      image_width: width,
      image_height: height,
      og_locale: og_locale(locale),
      og_alternate: og_locale(Locale.other_locale(locale)),
      json_ld: page == :home && json_ld(locale)
    }
  end

  defp image_alt(locale) do
    with_locale(locale, fn ->
      gettext("Quién es mi amigo invisible: sorteo de amigo invisible online con chat anónimo")
    end)
  end

  defp og_locale("es"), do: "es_ES"
  defp og_locale("en"), do: "en_US"

  # Datos estructurados de la portada. Las preguntas son las mismas que se
  # ven en la página (Google exige que coincidan).
  defp json_ld(locale) do
    name = app_name(locale)
    home = url(:home, locale)
    description = description(:home, locale)

    features =
      with_locale(locale, fn ->
        [
          gettext("Sorteo de amigo invisible al instante"),
          gettext("Sorteo rápido sin registro ni email"),
          gettext("Invitaciones por email o con un enlace para WhatsApp"),
          gettext("Exclusiones: parejas que no se regalan entre sí"),
          gettext("Chat anónimo con tu amigo invisible"),
          gettext("Modalidad ciega por colores"),
          gettext("Wishlist para acertar con el regalo"),
          gettext("Mensajes cifrados")
        ]
      end)

    faq =
      locale
      |> QuienEsMiAmigoInvisibleWeb.PageHTML.faq_items()
      |> Enum.map(fn {question, answer} ->
        %{
          "@type" => "Question",
          "name" => question,
          "acceptedAnswer" => %{"@type" => "Answer", "text" => answer}
        }
      end)

    publisher = %{"@type" => "Organization", "name" => "Akorda", "url" => "https://akorda.es"}

    [
      %{
        "@context" => "https://schema.org",
        "@type" => "WebApplication",
        "name" => name,
        "alternateName" => with_locale(locale, fn -> gettext("Amigo invisible online") end),
        "url" => home,
        "description" => description,
        "inLanguage" => locale,
        "applicationCategory" => "LifestyleApplication",
        "operatingSystem" => "Web, Android, iOS",
        "browserRequirements" => "Requires JavaScript",
        "image" => Locale.url_for(locale, "/images/og-#{locale}.png"),
        "offers" => %{"@type" => "Offer", "price" => "0", "priceCurrency" => "EUR"},
        "featureList" => features,
        "publisher" => publisher
      },
      %{
        "@context" => "https://schema.org",
        "@type" => "WebSite",
        "name" => name,
        "url" => home,
        "inLanguage" => locale,
        "publisher" => publisher
      },
      %{"@context" => "https://schema.org", "@type" => "FAQPage", "mainEntity" => faq}
    ]
    |> JSON.encode!()
    # Dentro de <script>: que ningún texto pueda cerrar la etiqueta.
    |> String.replace("</", "<\\/")
  end

  defp with_locale(locale, fun),
    do: Gettext.with_locale(QuienEsMiAmigoInvisibleWeb.Gettext, locale, fun)
end
