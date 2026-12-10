defmodule QuienEsMiAmigoInvisibleWeb.GettextSystemCatalog do
  @moduledoc """
  Catálogo de mensajes de sistema (dominio "default") traducidos en
  runtime.

  Los mensajes de sistema se PERSISTEN en las conversaciones al crearse
  (idioma del grupo, ver `Groups.system_message/3`), así que el extractor
  de Gettext no ve sus msgid. Las llamadas literales de aquí hacen que
  `mix gettext.extract` los mantenga en `default.pot` y los `.po` no los
  den por obsoletos en los merges.

  Si añades un mensaje de sistema nuevo en `Groups`, añade aquí su
  entrada. El valor de retorno de `catalog/0` no se usa en ningún sitio.
  """

  use Gettext, backend: QuienEsMiAmigoInvisibleWeb.Gettext

  @doc false
  def catalog do
    [
      gettext("Esta conversación se ha cerrado porque alguien abandonó el grupo."),
      gettext("Esta conversación se reasignó porque alguien abandonó el grupo."),
      gettext("La fecha/lugar de entrega ha cambiado: %{details}", details: "…")
    ]
  end
end
