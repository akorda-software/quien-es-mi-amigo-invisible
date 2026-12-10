defmodule QuienEsMiAmigoInvisible.Repo.Migrations.DeleteDrawSystemMessages do
  @moduledoc """
  Quita de los chats existentes la píldora "¡Sorteo hecho! Ya puedes
  hablar con tu amigo invisible." (y su versión inglesa): era redundante
  (tener el chat abierto ya dice que puedes escribir) y el sorteo ya no la
  crea. El resto de mensajes de sistema se mantienen.
  """

  use Ecto.Migration

  def up do
    execute """
    DELETE FROM messages
    WHERE role = 'system'
      AND body IN (
        '¡Sorteo hecho! Ya puedes hablar con tu amigo invisible.',
        'Draw done! You can chat with your Secret Santa now.'
      )
    """
  end

  # No se recrean: eran avisos informativos sin valor histórico.
  def down, do: :ok
end
