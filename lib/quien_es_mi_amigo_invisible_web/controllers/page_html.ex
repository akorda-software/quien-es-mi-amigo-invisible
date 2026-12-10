defmodule QuienEsMiAmigoInvisibleWeb.PageHTML do
  @moduledoc """
  This module contains pages rendered by PageController.

  See the `page_html` directory for all templates available.
  """
  use QuienEsMiAmigoInvisibleWeb, :html

  embed_templates "page_html/*"

  @doc """
  Letras del titular de la landing, deletreadas por el efecto bleed.
  Cada idioma deletrea su propia palabra ("sorteo" / "draw").
  """
  def landing_letters("en"), do: ~w(d r a w)
  def landing_letters(_es), do: ~w(s o r t e o)

  @doc """
  Reparto de ejemplo de la landing (boleto, fila de nombres y círculo del
  sorteo), con nombres típicos de cada idioma. Los papeles van por
  posición: los dos primeros son la pareja bloqueada y el tercero no
  regala al quinto.
  """
  def landing_names("en"), do: ~w(Emma Jack Lily Mia Sam Amy Ben Chloe)
  def landing_names(_es), do: ~w(Marta Luis Noa Iria Pau Ana Bruno Carla)

  @doc "Ruta de creación del sorteo rápido en cada idioma."
  def quick_draw_path("en"), do: ~p"/quick-draw"
  def quick_draw_path(_es), do: ~p"/sorteo-rapido"

  @doc """
  Preguntas frecuentes de la landing, en el idioma dado. Las mismas
  alimentan los datos estructurados (FAQPage) de `Seo`: Google exige que
  lo marcado coincida con lo visible.
  """
  def faq_items(locale) do
    Gettext.with_locale(QuienEsMiAmigoInvisibleWeb.Gettext, locale || "es", fn ->
      [
        {gettext("¿Es gratis?"),
         gettext(
           "Sí, totalmente gratis y sin anuncios. Crea todos los grupos que quieras: familia, amigos, la oficina…"
         )},
        {gettext("¿Cómo funciona el sorteo de amigo invisible online?"),
         gettext(
           "Creas el grupo, invitas a la gente por email o compartiendo un enlace (por WhatsApp, por ejemplo) y, cuando han aceptado al menos tres personas, sorteas. Cada cual ve solo a quién le regala."
         )},
        {gettext("¿Hace falta cuenta para jugar?"),
         gettext(
           "En los grupos, sí: cada persona entra con su email o con Google, y así hay chat anónimo y wishlists. Si solo queréis el sorteo, el sorteo rápido no pide cuenta ni email: compartes un enlace y cada uno descubre a quién regala."
         )},
        {gettext("¿Puedo evitar que una pareja se regale entre sí?"),
         gettext(
           "Sí. Antes del sorteo puedes bloquear combinaciones y el sorteo las respeta todas: nunca les tocará regalarse entre ellos."
         )},
        {gettext("¿Se puede repetir el sorteo?"),
         gettext(
           "No. Si alguien se baja después, se repara la cadena: quien le regalaba pasa a regalar a quien le tocaba a esa persona."
         )},
        {gettext("¿Qué pasa en la modalidad ciega?"),
         gettext(
           "Nadie ve nombres de destino. Ves tu color y el color del paquete que tienes que dejar. El chat sigue siendo anónimo."
         )},
        {gettext("¿Es lo mismo que el amigo secreto?"),
         gettext(
           "Sí: amigo invisible, amigo secreto o Secret Santa, es el mismo juego de regalos. Y los chats se guardan cifrados."
         )}
      ]
    end)
  end
end
