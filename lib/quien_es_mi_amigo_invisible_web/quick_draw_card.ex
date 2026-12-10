defmodule QuienEsMiAmigoInvisibleWeb.QuickDrawCard do
  @moduledoc """
  Vista previa del enlace de un sorteo rápido al compartirlo (WhatsApp, X,
  Facebook…): textos de la tarjeta, descripción y mensaje que acompaña al
  enlace.

  La imagen la dibuja el navegador de quien organiza con el mismo dibujo
  que las invitaciones de grupo (hook `InviteImage`, canvas 1200×630) y la
  sube; `key/1` resume los textos para rehacerla si cambian.
  """

  use Gettext, backend: QuienEsMiAmigoInvisibleWeb.Gettext

  alias QuienEsMiAmigoInvisibleWeb.GroupComponents, as: GC
  alias QuienEsMiAmigoInvisibleWeb.Locale

  # Súbelo si cambia el dibujo: todas las imágenes se rehacen.
  @design_version "quick-v1"

  @doc "Textos de la tarjeta (`draw` es la vista pública del sorteo)."
  def texts(draw, locale) do
    with_locale(locale, fn ->
      %{
        "lang" => locale,
        "kicker" => gettext("Amigo invisible · Sorteo hecho"),
        "group" => draw.name,
        "organizer" => nil,
        "date" => date(draw),
        "budget" => budget(draw),
        "mode" => people(draw),
        "ticket" => gettext("Ya está sorteado. ¿A quién le regalas?"),
        "cta" => gettext("Descúbrelo"),
        "domain" => Locale.host_for(locale)
      }
    end)
  end

  @doc "Resumen de lo que muestra la tarjeta (16 caracteres hex)."
  def key(texts) do
    :crypto.hash(:sha256, [@design_version, :erlang.term_to_binary(Enum.sort(texts))])
    |> Base.encode16(case: :lower)
    |> binary_part(0, 16)
  end

  @doc "Descripción de la vista previa: «24 dic 2026 · 20 EUR · 6 personas. …»."
  def description(draw, locale) do
    with_locale(locale, fn ->
      details = Enum.join(Enum.reject([date(draw), budget(draw), people(draw)], &is_nil/1), " · ")

      details <>
        ". " <>
        gettext("El sorteo ya está hecho. Entra, elige tu nombre y descubre a quién regalas.")
    end)
  end

  @doc "Mensaje que acompaña al enlace al compartirlo por WhatsApp."
  def share_text(draw, locale) do
    with_locale(locale, fn ->
      details =
        [
          date(draw) && "📅 " <> date(draw),
          budget(draw) && "💶 " <> budget(draw),
          draw.exchange_place && "📍 " <> draw.exchange_place
        ]
        |> Enum.reject(&is_nil/1)
        |> Enum.join(" · ")

      [
        "🎁 " <>
          gettext("Ya está hecho el sorteo del amigo invisible «%{name}».", name: draw.name),
        if(details != "", do: details),
        gettext("Entra, elige tu nombre y descubre a quién le regalas:")
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.join("\n")
    end)
  end

  defp with_locale(locale, fun),
    do: Gettext.with_locale(QuienEsMiAmigoInvisibleWeb.Gettext, locale, fun)

  defp date(%{exchange_date: %Date{} = date}), do: GC.format_date(date)
  defp date(_draw), do: nil

  defp budget(%{budget_amount: %Decimal{} = amount, budget_currency: currency}),
    do: "#{amount |> Decimal.normalize() |> Decimal.to_string(:normal)} #{currency}"

  defp budget(_draw), do: nil

  defp people(draw), do: ngettext("1 persona", "%{count} personas", length(draw.participants))
end
