defmodule QuienEsMiAmigoInvisibleWeb.GiftIdeas do
  @moduledoc """
  Ideas de regalo orientativas para la página del sorteo rápido, según el
  presupuesto. El importe se lleva a euros con un cambio aproximado solo
  para elegir el tramo; si la moneda no tiene cambio fiable (o no hay
  presupuesto) salen ideas generales.
  """

  use Gettext, backend: QuienEsMiAmigoInvisibleWeb.Gettext

  # Euros por unidad, a ojo: solo decide el tramo de ideas.
  @to_eur %{
    "EUR" => 1.0,
    "USD" => 0.92,
    "GBP" => 1.17,
    "MXN" => 0.05,
    "CLP" => 0.001,
    "COP" => 0.00023
  }

  @doc "Lista de ideas (textos ya traducidos) para un presupuesto."
  def for_budget(amount, currency) do
    case tier(amount, currency) do
      :up_to_10 ->
        [
          gettext("Una taza con un mensaje que le haga gracia"),
          gettext("Calcetines divertidos"),
          gettext("Chocolate o turrón artesano"),
          gettext("Una planta pequeña o un cactus"),
          gettext("Una libreta bonita"),
          gettext("Un juego de cartas de bolsillo")
        ]

      :up_to_20 ->
        [
          gettext("Un libro de su autor o tema favorito"),
          gettext("Un juego de mesa rápido para jugar en grupo"),
          gettext("Una vela aromática"),
          gettext("Gorro, guantes o bufanda"),
          gettext("Un puzle de 500 piezas"),
          gettext("Un kit para preparar cócteles")
        ]

      :up_to_35 ->
        [
          gettext("Una cesta de productos gourmet"),
          gettext("Entradas de cine, teatro o un concierto"),
          gettext("Un altavoz bluetooth pequeño"),
          gettext("Un juego de mesa para toda la familia"),
          gettext("Un kit de spa para casa"),
          gettext("Algo para su afición: cocina, deporte, plantas…")
        ]

      :up_to_60 ->
        [
          gettext("Una experiencia: escape room, cata o taller"),
          gettext("Una pulsera de actividad"),
          gettext("Un perfume o una colonia"),
          gettext("Una mochila o un neceser de calidad"),
          gettext("Unos meses de suscripción: música, series o revistas"),
          gettext("Una lámpara o un objeto de diseño")
        ]

      :over_60 ->
        [
          gettext("Una escapada o una experiencia para dos"),
          gettext("Unos auriculares con cancelación de ruido"),
          gettext("Una cámara instantánea"),
          gettext("Un pequeño electrodoméstico de cocina"),
          gettext("Ropa de abrigo de buena calidad"),
          gettext("Una cena en un buen restaurante")
        ]

      :any ->
        [
          gettext("Algo hecho a mano"),
          gettext("Una experiencia en vez de un objeto"),
          gettext("Un libro con dedicatoria"),
          gettext("Algo rico de comer o de beber"),
          gettext("Algo para su afición"),
          gettext("Gorro, guantes o bufanda")
        ]
    end
  end

  defp tier(%Decimal{} = amount, currency), do: tier(Decimal.to_float(amount), currency)

  defp tier(amount, currency) when is_number(amount) and amount > 0 do
    case Map.fetch(@to_eur, currency) do
      {:ok, rate} ->
        eur = amount * rate

        cond do
          eur <= 12 -> :up_to_10
          eur <= 22 -> :up_to_20
          eur <= 38 -> :up_to_35
          eur <= 65 -> :up_to_60
          true -> :over_60
        end

      :error ->
        :any
    end
  end

  defp tier(_amount, _currency), do: :any
end
