defmodule QuienEsMiAmigoInvisible.Repo.Migrations.AlterMessagesTimestampsToUsec do
  @moduledoc """
  Los mensajes creados en el mismo segundo con UUID aleatorio no tenían
  orden estable con timestamps de segundos: se amplía la precisión a
  microsegundos para que (inserted_at, id) ordene y page correctamente
  envíos rápidos.
  """

  use Ecto.Migration

  def change do
    alter table(:messages) do
      modify :inserted_at, :utc_datetime_usec, from: :utc_datetime
      modify :updated_at, :utc_datetime_usec, from: :utc_datetime
    end
  end
end
