defmodule QuienEsMiAmigoInvisibleWeb.InviteCard do
  @moduledoc """
  Tarjeta de vista previa del enlace de invitación (lo que se ve al
  compartirlo por WhatsApp, X o Facebook) y el texto que acompaña al enlace.

  El servidor no tiene con qué dibujar texto en una imagen, así que la
  dibuja el navegador de quien invita (hook `InviteImage`, canvas
  1200×630) con los textos de `texts/3`, ya traducidos, y la sube.
  `key/1` resume esos textos: si cambia algo (nombre, fecha, presupuesto,
  idioma…) la imagen se rehace sola la próxima vez que se abre el grupo.
  """

  use Gettext, backend: QuienEsMiAmigoInvisibleWeb.Gettext

  alias QuienEsMiAmigoInvisibleWeb.GroupComponents, as: GC
  alias QuienEsMiAmigoInvisibleWeb.Locale

  # Súbelo si cambia el dibujo: todas las imágenes se rehacen.
  @design_version "v1"

  @doc """
  Textos de la tarjeta para un grupo (`group` de la vista del grupo o de
  la vista previa del enlace), quién organiza y el idioma.
  """
  def texts(group, organizer, locale) do
    Gettext.with_locale(QuienEsMiAmigoInvisibleWeb.Gettext, locale, fn ->
      %{
        "lang" => locale,
        "kicker" => gettext("Te invitan al amigo invisible"),
        "group" => group_name(group),
        "organizer" => organizer && gettext("Organiza %{name}", name: organizer),
        "date" => date(group),
        "budget" => budget(group),
        "mode" => GC.mode_label(group.mode),
        "ticket" => gettext("¿A quién te tocará?"),
        "cta" => gettext("Únete al sorteo"),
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

  @doc """
  Texto para compartir junto al enlace (WhatsApp y el menú de compartir
  del móvil): invitación, fecha y presupuesto si los hay.
  """
  def share_text(group, locale) do
    Gettext.with_locale(QuienEsMiAmigoInvisibleWeb.Gettext, locale, fn ->
      details =
        [date(group) && "📅 " <> date(group), budget(group) && "💶 " <> budget(group)]
        |> Enum.reject(&is_nil/1)
        |> Enum.join(" · ")

      [
        "🎁 " <> gettext("¡Te invito a mi amigo invisible «%{group}»!", group: group_name(group)),
        if(details != "", do: details),
        gettext("Apúntate aquí y espera al sorteo:")
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.join("\n")
    end)
  end

  defp group_name(%{name: name}), do: name
  defp group_name(%{group_name: name}), do: name

  defp date(%{date_enabled: true, exchange_date: %Date{} = date}), do: GC.format_date(date)
  defp date(_group), do: nil

  defp budget(%{budget_enabled: true, budget_amount: %Decimal{} = amount} = group) do
    amount =
      amount
      |> Decimal.normalize()
      |> Decimal.to_string(:normal)

    "#{amount} #{group.budget_currency}"
  end

  defp budget(_group), do: nil
end
