defmodule QuienEsMiAmigoInvisibleWeb.GettextErrorCatalog do
  @moduledoc """
  Catálogo de mensajes de changeset traducidos en runtime.

  Los mensajes custom de validación viven como literales en las opciones
  `message:` de los schemas (`User`, `Group`, `Membership`, `Message`...)
  y se traducen al renderizar con `CoreComponents.translate_error/1`
  (dominio "errors"). Como el extractor de Gettext no ve esas cadenas
  (no son llamadas gettext), este módulo las referencia de forma literal
  para que `mix gettext.extract` las mantenga en `errors.pot` y los
  `.po` no las den por obsoletas en los merges.

  Si añades un `message:` nuevo a un schema, añade aquí su entrada. El
  valor de retorno de `catalog/0` no se usa en ningún sitio.
  """

  use Gettext, backend: QuienEsMiAmigoInvisibleWeb.Gettext

  @doc false
  def catalog do
    [
      # Accounts.User
      dgettext("errors", "no coincide con la contraseña"),
      dgettext("errors", "no puede estar vacío"),
      dgettext("errors", "no parece un email válido"),
      dgettext("errors", "es demasiado largo"),
      dgettext("errors", "ya tiene una cuenta asociada"),
      dgettext("errors", "no ha cambiado"),
      dgettext("errors", "debe tener entre 2 y 60 caracteres"),
      dgettext("errors", "no puede estar vacía"),
      dgettext("errors", "debe tener entre 8 y 72 caracteres"),
      dgettext("errors", "debe incluir al menos una letra"),
      dgettext("errors", "debe incluir al menos un número"),
      # Groups.Group
      dgettext("errors", "debe ser clásica o ciega"),
      dgettext("errors", "debe tener entre 3 y 60 caracteres"),
      dgettext("errors", "no es editable en este estado del grupo"),
      dgettext("errors", "debe tener como máximo 200 caracteres"),
      dgettext("errors", "debe tener como máximo 500 caracteres"),
      dgettext("errors", "falta el importe del presupuesto"),
      dgettext("errors", "debe ser mayor que cero"),
      dgettext("errors", "moneda no soportada"),
      dgettext("errors", "falta la fecha de entrega"),
      # Groups.Membership / Exclusion / Draw
      dgettext("errors", "ese bloqueo ya existe"),
      dgettext("errors", "esta cuenta ya tiene una membresía en este grupo"),
      dgettext("errors", "este participante ya tiene una conversación activa como giver"),
      dgettext("errors", "este participante ya tiene una conversación activa como receiver"),
      dgettext("errors", "no se puede bloquear a la misma persona (A → A)"),
      dgettext("errors", "un participante no puede regalarse a sí mismo"),
      dgettext("errors", "ya tiene una invitación a este grupo"),
      # QuickDraws.QuickDraw
      dgettext("errors", "hacen falta al menos 3 personas"),
      dgettext("errors", "como máximo 50 personas"),
      dgettext("errors", "«%{name}» es demasiado largo (máximo 40)"),
      dgettext("errors", "«%{name}» está repetido: añade una inicial para distinguirlos"),
      dgettext("errors", "demasiados bloqueos"),
      dgettext("errors", "elige las dos personas de cada bloqueo"),
      dgettext("errors", "un bloqueo necesita dos personas distintas"),
      dgettext("errors", "«%{name}» ya no está en la lista"),
      dgettext("errors", "con estos bloqueos no hay forma de sortear: quita alguno")
    ]
  end
end
