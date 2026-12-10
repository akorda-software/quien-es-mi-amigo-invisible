defmodule QuienEsMiAmigoInvisibleWeb.ErrorHTMLTest do
  use QuienEsMiAmigoInvisibleWeb.ConnCase, async: true

  # Bring render_to_string/4 for testing custom views
  import Phoenix.Template, only: [render_to_string: 4]

  test "renders a friendly 404.html" do
    html = render_to_string(QuienEsMiAmigoInvisibleWeb.ErrorHTML, "404", "html", [])

    assert html =~ "Aquí no hay ningún regalo"
    assert html =~ ~s|href="/dashboard"|
  end

  test "renders 500.html" do
    # Mensaje localizado (msgids en español, dominio por defecto).
    assert render_to_string(QuienEsMiAmigoInvisibleWeb.ErrorHTML, "500", "html", []) ==
             "Algo ha fallado de nuestro lado"
  end
end
