defmodule QuienEsMiAmigoInvisible.Repo.Migrations.AddLocaleToUsersAndGroups do
  use Ecto.Migration

  def change do
    # Idioma preferido del usuario: decide en qué idioma se le escriben
    # los emails de cuenta. Lo fija la app al registrarse (locale del
    # dominio de entrada), nunca el usuario por attrs.
    alter table(:users) do
      add :preferred_locale, :string, null: false, default: "es"
    end

    # Idioma del grupo: idioma de las invitaciones y notificaciones del
    # juego. Lo fija el contexto al crear (locale del creador).
    alter table(:groups) do
      add :locale, :string, null: false, default: "es"
    end
  end
end
