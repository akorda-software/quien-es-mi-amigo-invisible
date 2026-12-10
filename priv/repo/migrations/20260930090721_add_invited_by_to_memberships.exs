defmodule QuienEsMiAmigoInvisible.Repo.Migrations.AddInvitedByToMemberships do
  @moduledoc """
  Quién escribió el email de cada invitación: es la base de las
  sugerencias al invitar (solo emails que tú mismo has escrito antes, nunca
  los de otros miembros, que la app no enseña). Sin relleno de datos
  antiguos: no se sabe con certeza quién invitó, y adivinarlo podría
  enseñarle a alguien un email que nunca vio.
  """

  use Ecto.Migration

  def change do
    alter table(:memberships) do
      add :invited_by_user_id, references(:users, on_delete: :nilify_all)
    end

    create index(:memberships, [:invited_by_user_id], where: "invited_by_user_id IS NOT NULL")
  end
end
