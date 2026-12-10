defmodule QuienEsMiAmigoInvisibleWeb.GiftShop do
  @moduledoc """
  Ideas de regalo con enlace a una búsqueda de Amazon ya filtrada por el
  presupuesto (entre la mitad y el total, ordenada por valoraciones), para
  la página del sorteo rápido.

  La tienda sale de la moneda (EUR → amazon.es, GBP → amazon.co.uk, USD →
  amazon.com, MXN → amazon.com.mx) y la búsqueda va en su idioma. Con
  monedas sin tienda de Amazon no hay enlaces (`marketplace/1` es `nil`).

  Afiliados: si `:amazon_tags` tiene etiqueta para esa tienda (en
  `config.exs`: `amazon.es` → `kukapu-21`, `amazon.com` → `kukapu-20` y
  `amazon.co.uk` → `kukapu0e-21`; la variable
  `AMAZON_ASSOCIATE_TAGS` la sustituye), va en el enlace. Sin etiqueta los
  enlaces funcionan igual, sin comisión.
  """

  use Gettext, backend: QuienEsMiAmigoInvisibleWeb.Gettext

  @marketplaces %{
    "EUR" => %{host: "amazon.es", lang: "es"},
    "GBP" => %{host: "amazon.co.uk", lang: "en"},
    "USD" => %{host: "amazon.com", lang: "en"},
    "MXN" => %{host: "amazon.com.mx", lang: "es"}
  }

  # {id, búsqueda en español, búsqueda en inglés}. Los dos primeros salen
  # como tarjetas con ilustración; el resto, como botones.
  @categories [
    {:originals, "regalos originales", "unique gifts"},
    {:kitchen, "regalo cocina café", "kitchen coffee gift"},
    {:games, "juego de mesa", "board game"},
    {:books, "libros regalo", "books gift"},
    {:home, "velas decoración regalo", "candles home decor gift"},
    {:selfcare, "set regalo autocuidado", "self care gift set"}
  ]

  @doc "Tienda de Amazon para la moneda, o `nil`."
  def marketplace(currency), do: Map.get(@marketplaces, currency)

  @doc """
  Categorías con su enlace para un presupuesto: `[%{id, label, emoji, url}]`
  (vacía si la moneda no tiene tienda).
  """
  def categories(amount, currency) do
    case marketplace(currency) do
      nil ->
        []

      shop ->
        Enum.map(@categories, fn {id, es, en} ->
          query = if shop.lang == "es", do: es, else: en
          %{id: id, label: label(id), emoji: emoji(id), url: search_url(shop, query, amount)}
        end)
    end
  end

  defp search_url(shop, query, amount) do
    params =
      [{"k", query}]
      |> Kernel.++(price_filter(amount))
      |> Kernel.++([{"s", "review-rank"}])
      |> Kernel.++(if tag = tag(shop.host), do: [{"tag", tag}], else: [])

    "https://www." <> shop.host <> "/s?" <> URI.encode_query(params, :rfc3986)
  end

  # Precio en céntimos de la moneda de la tienda: de la mitad al total.
  defp price_filter(%Decimal{} = amount) do
    cents = amount |> Decimal.mult(100) |> Decimal.round(0) |> Decimal.to_integer()

    if cents > 0,
      do: [{"rh", "p_36:#{div(cents, 2)}-#{cents}"}],
      else: []
  end

  defp price_filter(_amount), do: []

  defp tag(host) do
    :quien_es_mi_amigo_invisible
    |> Application.get_env(:amazon_tags, %{})
    |> Map.get(host)
  end

  defp label(:originals), do: gettext("Regalos originales")
  defp label(:kitchen), do: gettext("Cocina y café")
  defp label(:games), do: gettext("Juegos de mesa")
  defp label(:books), do: gettext("Libros")
  defp label(:home), do: gettext("Velas y deco")
  defp label(:selfcare), do: gettext("Autocuidado")

  defp emoji(:originals), do: "🎁"
  defp emoji(:kitchen), do: "☕"
  defp emoji(:games), do: "🎲"
  defp emoji(:books), do: "📚"
  defp emoji(:home), do: "🕯️"
  defp emoji(:selfcare), do: "🛁"
end
