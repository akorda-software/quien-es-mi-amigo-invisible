defmodule QuienEsMiAmigoInvisible.Repo.Migrations.RemoveDisplayNameFromMemberships do
  @moduledoc """
  El nombre visible se lee siempre de la cuenta (`users.name`): la copia
  que guardaba la membresía al unirse se quedaba vieja si cambiabas tu
  nombre. El código dejó de usarla en un despliegue anterior, así que
  ya se puede borrar sin que un contenedor viejo falle a mitad del relevo.
  """

  use Ecto.Migration

  def change do
    alter table(:memberships) do
      remove :display_name, :text
    end
  end
end
