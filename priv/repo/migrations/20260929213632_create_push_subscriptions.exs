defmodule QuienEsMiAmigoInvisible.Repo.Migrations.CreatePushSubscriptions do
  @moduledoc """
  Notificaciones del navegador (Web Push):

    * `push_subscriptions`: una fila por navegador suscrito (el
      `endpoint` identifica la suscripción). `locale` es el del dominio
      donde se activó, para el idioma del aviso y el enlace al pulsarlo.
    * `conversations.*_pushed_at`: último aviso enviado a cada lado. Solo
      se vuelve a avisar de un chat cuando lo has leído después.
  """

  use Ecto.Migration

  def change do
    create table(:push_subscriptions, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :endpoint, :text, null: false
      add :p256dh, :string, null: false
      add :auth, :string, null: false
      add :locale, :string, null: false, default: "es"

      timestamps(type: :utc_datetime)
    end

    create unique_index(:push_subscriptions, [:endpoint])
    create index(:push_subscriptions, [:user_id])

    alter table(:conversations) do
      add :giver_pushed_at, :utc_datetime_usec
      add :receiver_pushed_at, :utc_datetime_usec
    end
  end
end
