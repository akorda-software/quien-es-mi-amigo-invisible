defmodule QuienEsMiAmigoInvisible.Groups.Notification do
  @moduledoc """
  Outbox transaccional de notificaciones por email (SPEC sección 11).

  El dominio solo **encola** filas dentro de las mismas transacciones de
  negocio; un worker posterior las lee y las envía. Nunca se envía email
  directamente desde el dominio.

  Invariantes:

    * `dedup_key` único: la misma notificación lógica no se encola dos
      veces (idempotencia ante dobles clics y reintentos).
    * `payload` no contiene secretos: sin el mapa del sorteo, sin colores
      ajenos ni emails de terceros.
    * `kind` ∈ `invitation` | `drawn` | `reassigned` | `reminder`.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @kinds ~w(invitation drawn reassigned reminder)

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "notifications" do
    field :group_id, :binary_id
    field :membership_id, :binary_id
    field :kind, :string
    field :dedup_key, :string
    field :payload, :map, default: %{}
    field :delivered_at, :utc_datetime
    field :attempts, :integer, default: 0

    timestamps(type: :utc_datetime)
  end

  @doc """
  Changeset de encolado. Se inserta con `on_conflict: :nothing` sobre
  `dedup_key`, por eso no necesita constraint de unicidad en cambiosets.
  """
  def changeset(notification, attrs) do
    change(notification, Map.new(attrs))
    |> validate_required([:group_id, :membership_id, :kind, :dedup_key])
    |> validate_inclusion(:kind, @kinds)
  end

  @doc """
  Marca la notificación como entregada.
  """
  def delivered_changeset(notification) do
    change(notification, delivered_at: notification.delivered_at || DateTime.utc_now(:second))
  end

  @doc """
  Registra un intento de envío fallido.
  """
  def attempted_changeset(notification) do
    change(notification, attempts: notification.attempts + 1)
  end
end
