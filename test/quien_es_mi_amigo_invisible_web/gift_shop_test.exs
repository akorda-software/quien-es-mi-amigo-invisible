defmodule QuienEsMiAmigoInvisibleWeb.GiftShopTest do
  # Toca la configuración global (:amazon_tags).
  use ExUnit.Case, async: false

  alias QuienEsMiAmigoInvisibleWeb.GiftShop

  setup do
    previous = Application.get_env(:quien_es_mi_amigo_invisible, :amazon_tags)
    on_exit(fn -> Application.put_env(:quien_es_mi_amigo_invisible, :amazon_tags, previous) end)
    Application.put_env(:quien_es_mi_amigo_invisible, :amazon_tags, %{})
  end

  defp url(amount, currency, id \\ :originals) do
    amount
    |> GiftShop.categories(currency)
    |> Enum.find(&(&1.id == id))
    |> Map.fetch!(:url)
    |> URI.parse()
  end

  test "busca en la tienda de la moneda, en su idioma y filtrando por el presupuesto" do
    es = url(Decimal.new("20"), "EUR")
    assert es.host == "www.amazon.es"
    assert es.path == "/s"
    query = URI.decode_query(es.query)
    assert query["k"] == "regalos originales"
    assert query["rh"] == "p_36:1000-2000"
    assert query["s"] == "review-rank"
    refute Map.has_key?(query, "tag")

    us = url(Decimal.new("25.50"), "USD", :games)
    assert us.host == "www.amazon.com"
    assert URI.decode_query(us.query)["k"] == "board game"
    assert URI.decode_query(us.query)["rh"] == "p_36:1275-2550"

    assert url(Decimal.new("300"), "MXN").host == "www.amazon.com.mx"
    assert url(Decimal.new("15"), "GBP").host == "www.amazon.co.uk"
  end

  test "sin presupuesto no filtra por precio; sin tienda no hay enlaces" do
    refute Map.has_key?(URI.decode_query(url(nil, "EUR").query), "rh")
    assert GiftShop.categories(Decimal.new("5000"), "CLP") == []
  end

  test "por defecto, la etiqueta de amazon.es es la de config.exs" do
    defaults = Config.Reader.read!("config/config.exs", env: :prod)[:quien_es_mi_amigo_invisible]

    assert defaults[:amazon_tags] == %{
             "amazon.es" => "kukapu-21",
             "amazon.com" => "kukapu-20",
             "amazon.co.uk" => "kukapu0e-21"
           }
  end

  test "con etiqueta de afiliado, va en el enlace de esa tienda" do
    Application.put_env(:quien_es_mi_amigo_invisible, :amazon_tags, %{"amazon.es" => "akorda-21"})

    assert URI.decode_query(url(Decimal.new("20"), "EUR").query)["tag"] == "akorda-21"
    refute Map.has_key?(URI.decode_query(url(Decimal.new("20"), "USD").query), "tag")
  end
end
