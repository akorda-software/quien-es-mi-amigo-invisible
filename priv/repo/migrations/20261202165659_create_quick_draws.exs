defmodule QuienEsMiAmigoInvisible.Repo.Migrations.CreateQuickDraws do
  @moduledoc """
  Sorteo rápido: amigo invisible sin cuentas ni emails. Se sortea al crear
  y se comparte un enlace público (`/s/<slug>`) donde cada persona elige
  su nombre una sola vez para ver a quién regala.

    * `quick_draws.admin_key_hash`: SHA-256 de la clave del organizador
      (la clave solo la tiene su navegador y su enlace de organizador).
    * `quick_draw_participants.claim_hash`: SHA-256 de la clave de quien
      ya ha descubierto ese nombre (su navegador y su enlace privado).
    * `quick_draw_participants.wishlist`: lista de deseos de quien
      descubrió ese nombre, cifrada (`Encrypted.Text`); solo la lee quien
      le regala.
    * `expires_on`: a partir de ese día se borra el sorteo entero.
    * `creator_key`: HMAC de la IP de quien lo creó, solo para limitar
      cuántos sorteos se crean desde una misma conexión.
    * `share_image`/`share_image_key`: PNG 1200×630 de la vista previa al
      compartir el enlace (lo dibuja el navegador de quien organiza) y el
      resumen de lo que muestra.
  """

  use Ecto.Migration

  def change do
    create table(:quick_draws, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :slug, :string, null: false
      add :admin_key_hash, :binary, null: false
      add :name, :string, null: false
      add :budget_amount, :decimal
      add :budget_currency, :string, null: false, default: "EUR"
      add :exchange_date, :date
      add :exchange_place, :string
      add :notes, :text
      add :locale, :string, null: false, default: "es"
      add :expires_on, :date, null: false
      add :creator_key, :binary
      add :share_image, :binary
      add :share_image_key, :string

      timestamps(type: :utc_datetime)
    end

    create unique_index(:quick_draws, [:slug])
    create index(:quick_draws, [:expires_on])
    create index(:quick_draws, [:creator_key, :inserted_at])

    create table(:quick_draw_participants, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :quick_draw_id, references(:quick_draws, type: :binary_id, on_delete: :delete_all),
        null: false

      add :name, :string, null: false
      add :position, :integer, null: false
      # Mismo sorteo; se rellena en el mismo INSERT (PostgreSQL comprueba
      # la clave ajena al final de la sentencia).
      add :receiver_id, references(:quick_draw_participants, type: :binary_id), null: false
      add :claim_hash, :binary
      add :claimed_at, :utc_datetime
      add :wishlist, :binary
    end

    create unique_index(:quick_draw_participants, [:quick_draw_id, :position])
    # Clave ajena a la propia tabla: sin índice, cada borrado (caducidad,
    # «borrar sorteo») recorre la tabla entera buscando quién le apuntaba.
    create index(:quick_draw_participants, [:receiver_id])
  end
end
