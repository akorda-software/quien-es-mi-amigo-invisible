defmodule QuienEsMiAmigoInvisible.Repo.Migrations.AddInviteTokenToGroups do
  @moduledoc """
  Enlace de invitación del grupo (`/join/<token>`): token aleatorio que se
  crea bajo demanda desde el lobby y se puede cambiar (el anterior deja de
  valer). Sin token, el grupo no admite entrar por enlace.
  """

  use Ecto.Migration

  def change do
    alter table(:groups) do
      add :invite_token, :string
    end

    create unique_index(:groups, [:invite_token])
  end
end
