defmodule QuienEsMiAmigoInvisibleWeb.ErrorHTML do
  @moduledoc """
  This module is invoked by your endpoint in case of errors on HTML requests.

  See config/config.exs.
  """

  use QuienEsMiAmigoInvisibleWeb, :html

  embed_templates "error_html/*"

  # Mensajes de estado para códigos sin plantilla propia. Los msgid van
  # en español (idioma fuente) y se extraen al llamar gettext/1 de forma
  # literal en `status_messages/0`.
  defp status_messages do
    %{
      "400" => gettext("Solicitud incorrecta"),
      "401" => gettext("No autenticado o sesión caducada"),
      "403" => gettext("No tienes acceso a esto"),
      "404" => gettext("Página no encontrada"),
      "406" => gettext("No aceptable"),
      "422" => gettext("Solicitud no procesable"),
      "429" => gettext("Demasiadas peticiones seguidas"),
      "500" => gettext("Algo ha fallado de nuestro lado"),
      "502" => gettext("Puerta de enlace incorrecta"),
      "503" => gettext("Servicio no disponible"),
      "504" => gettext("Tiempo de espera agotado")
    }
  end

  # All other templates are rendered based on their basename,
  # e.g. "418.html.heex" becomes "418" and so on for 404/500.
  def render(template, _assigns) do
    template
    |> String.replace_suffix(".html", "")
    |> then(&Map.get(status_messages(), &1, gettext("Algo ha fallado de nuestro lado")))
  end
end
