defmodule QuienEsMiAmigoInvisible.Repo.Migrations.CreateMembershipsUniqueUserPerGroupIndex do
  @moduledoc """
  Una sola membresía con `user_id` por (grupo, cuenta).

  Última línea de defensa contra duplicados de identidad: una misma
  cuenta (que pudo cambiar su email confirmado y recibir una nueva
  invitación) no puede acabar con dos membresías vinculadas al mismo
  grupo. Las filas de invitación sin cuenta (`user_id IS NULL`) no
  ocupan hueco.
  """

  use Ecto.Migration

  def change do
    create unique_index(:memberships, [:group_id, :user_id],
             where: "user_id IS NOT NULL",
             name: :memberships_group_id_user_id_index
           )
  end
end
