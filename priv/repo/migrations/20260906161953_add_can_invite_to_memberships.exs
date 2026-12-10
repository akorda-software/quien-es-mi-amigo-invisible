defmodule QuienEsMiAmigoInvisible.Repo.Migrations.AddCanInviteToMemberships do
  use Ecto.Migration

  def change do
    alter table(:memberships) do
      add :can_invite, :boolean, default: false, null: false
    end
  end
end
