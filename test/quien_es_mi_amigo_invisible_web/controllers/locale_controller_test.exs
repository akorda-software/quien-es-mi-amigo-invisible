defmodule QuienEsMiAmigoInvisibleWeb.LocaleControllerTest do
  use QuienEsMiAmigoInvisibleWeb.ConnCase

  describe "selector de idioma" do
    test "enlaza al cambio de idioma conservando la ruta actual", %{conn: conn} do
      html = conn |> get(~p"/users/register?ref=x") |> html_response(200)

      [href] =
        html
        |> LazyHTML.from_document()
        |> LazyHTML.query("#nav-language")
        |> LazyHTML.attribute("href")

      %URI{path: "/locale/switch", query: query} = URI.parse(href)
      assert %{"to" => "en", "redirect" => "/users/register?ref=x"} = URI.decode_query(query)
    end
  end

  describe "GET /locale/switch" do
    test "sin sesión salta a la misma ruta en el dominio del otro idioma", %{conn: conn} do
      conn = get(conn, ~p"/locale/switch?#{%{to: "en", redirect: "/users/log-in"}}")

      assert %URI{host: "en.localhost", path: "/users/log-in"} =
               conn |> redirected_to() |> URI.parse()
    end

    test "rechaza destinos fuera de la app", %{conn: conn} do
      conn = get(conn, ~p"/locale/switch?#{%{to: "en", redirect: "//evil.example"}}")

      assert %URI{host: "en.localhost", path: "/"} = conn |> redirected_to() |> URI.parse()
    end
  end
end
