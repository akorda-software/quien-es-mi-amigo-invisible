defmodule QuienEsMiAmigoInvisible.Repo.Migrations.AddScalingIndexes do
  use Ecto.Migration

  # Índices creados sin bloquear escrituras (CONCURRENTLY): fuera de la
  # transacción de la migración.
  @disable_ddl_transaction true
  @disable_migration_lock true

  def change do
    # Paginación por cursor (inserted_at, id) y último mensaje de cada chat
    # (ORDER BY inserted_at DESC, id DESC LIMIT 1) sin ordenar en memoria.
    create index(:messages, [:conversation_id, :inserted_at, :id], concurrently: true)
    drop index(:messages, [:conversation_id, :inserted_at], concurrently: true)

    # Borrado de membresías (FK ON DELETE NILIFY) sin recorrer todos los
    # mensajes.
    create index(:messages, [:sender_membership_id],
             where: "sender_membership_id IS NOT NULL",
             concurrently: true
           )

    # El worker de emails busca pendientes cada pocos segundos en una tabla
    # que solo crece: solo se indexan las no entregadas.
    create index(:notifications, [:inserted_at, :id],
             where: "delivered_at IS NULL",
             name: :notifications_pending_idx,
             concurrently: true
           )
  end
end
