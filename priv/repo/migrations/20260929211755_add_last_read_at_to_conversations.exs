defmodule QuienEsMiAmigoInvisible.Repo.Migrations.AddLastReadAtToConversations do
  @moduledoc """
  Lectura por lado de cada conversación, para contar mensajes sin leer
  (bandeja de chats, contador de la cabecera).

  Las conversaciones existentes se marcan como leídas ahora: sin eso,
  todo el historial previo aparecería de golpe como "sin leer".
  """

  use Ecto.Migration

  def up do
    alter table(:conversations) do
      add :giver_last_read_at, :utc_datetime_usec
      add :receiver_last_read_at, :utc_datetime_usec
    end

    execute "UPDATE conversations SET giver_last_read_at = now(), receiver_last_read_at = now()"
  end

  def down do
    alter table(:conversations) do
      remove :giver_last_read_at
      remove :receiver_last_read_at
    end
  end
end
