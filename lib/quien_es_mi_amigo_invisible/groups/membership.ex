defmodule QuienEsMiAmigoInvisible.Groups.Membership do
  @moduledoc """
  Membresía que unifica invitación y pertenencia (SPEC sección 4).

  Una fila por `(group_id, email)` cuyo `status` evoluciona:

    * `"pendiente"`  — invitada, esperando respuesta.
    * `"aceptada"`   — miembro del lobby (el creador nace aquí).
    * `"rechazada"`  — declinó la invitación (reinvitable).
    * `"caducada"`   — el grupo se canceló con la invitación viva.
    * `"expulsada"`  — el creador la expulsó (pre o post sorteo).
    * `"salido"`     — abandonó por su pie (pre o post sorteo).

  `user_id` se vincula **solo al aceptar** y únicamente si el email de la
  cuenta coincide exactamente (normalizado) con el email invitado.

  `wishlist` es privada (solo la ve el giver correspondiente) y
  `secret_color` solo existe en modalidad ciega tras el sorteo: jamás
  deben viajar ambos campos de otros miembros en un DTO.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @statuses ~w(pendiente aceptada rechazada caducada expulsada salido)
  @max_wishlist_length 5000

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "memberships" do
    field :group_id, :binary_id
    field :email, :string
    field :status, :string, default: "pendiente"
    field :user_id, :integer
    # Cifrada en reposo (Vault): en el código es un string normal.
    field :wishlist, QuienEsMiAmigoInvisible.Encrypted.Text
    # Quién escribió el email de la invitación (sugerencias al invitar).
    field :invited_by_user_id, :id
    field :secret_color, :string
    field :joined_at, :utc_datetime
    field :can_invite, :boolean, default: false

    timestamps(type: :utc_datetime)
  end

  @doc """
  Changeset de la membresía del creador: nace aceptada y vinculada.
  Todos los campos los fija el contexto, nunca attrs.
  """
  def creator_changeset(membership, attrs) do
    now = DateTime.utc_now(:second)

    change(membership, Map.merge(%{status: "aceptada", joined_at: now}, Map.new(attrs)))
    |> validate_inclusion(:status, @statuses)
    |> foreign_key_constraint(:group_id)
    |> unique_constraint(:email,
      name: :memberships_group_id_email_index,
      message: "ya tiene una invitación a este grupo"
    )
  end

  @doc """
  Changeset de invitación (solo `email`); el estado arranca en
  `"pendiente"`. El email se normaliza (trim + downcase).
  """
  def invitation_changeset(membership, email) do
    change(membership, email: normalize_email(email), status: "pendiente")
    |> validate_required([:email], message: "no puede estar vacío")
    |> validate_format(:email, ~r/^[^@,;\s]+@[^@,;\s]+$/, message: "no parece un email válido")
    |> validate_length(:email, max: 160, message: "es demasiado largo")
    |> unique_constraint(:email,
      name: :memberships_group_id_email_index,
      message: "ya tiene una invitación a este grupo"
    )
  end

  @doc """
  Changeset de aceptación: vincula la cuenta (email exacto verificado por
  el contexto). El nombre visible no se copia: se lee siempre de la
  cuenta (`users.name`), así un cambio de perfil llega a todos sus grupos.

  La identidad aceptada es `user_id`: el índice único parcial
  `(group_id, user_id)` impide en BD dos membresías de la misma cuenta
  en el mismo grupo (p.ej. tras cambiar el email confirmado y aceptar
  una invitación nueva). El email invitado se conserva como histórico.
  """
  def accept_changeset(membership, user) do
    change(membership, %{
      status: "aceptada",
      user_id: user.id,
      joined_at: DateTime.utc_now(:second)
    })
    |> validate_inclusion(:status, @statuses)
    |> unique_constraint(:user_id,
      name: :memberships_group_id_user_id_index,
      message: "esta cuenta ya tiene una membresía en este grupo"
    )
  end

  @doc """
  Changeset de rechazo de invitación.

  `link_user?: false` evita vincular `user_id` cuando la misma cuenta ya
  ocupa el hueco del índice único en este grupo con otra membresía (la
  invitación queda rechazada sin user_id).
  """
  def reject_changeset(membership, user, opts \\ []) do
    link_user? = Keyword.get(opts, :link_user?, true)

    user_id =
      if link_user?, do: membership.user_id || user.id, else: membership.user_id

    change(membership, %{status: "rechazada", user_id: user_id})
    |> validate_inclusion(:status, @statuses)
  end

  @doc """
  Otorga o retira el permiso de invitar a una membresía aceptada.
  Solo lo fija el contexto (el creador), nunca attrs de UI.
  """
  def invite_rights_changeset(membership, can_invite) when is_boolean(can_invite) do
    change(membership, %{can_invite: can_invite})
  end

  @doc """
  Desvincula la cuenta de una membresía terminal (reconciliación tras
  cambio de email confirmado): conserva estado y email histórico para
  auditoría y libera el hueco del índice único `(group_id, user_id)`
  para la nueva membresía aceptada.
  """
  def unlink_user_changeset(membership) do
    change(membership, %{user_id: nil})
  end

  @doc """
  Reinicia una membresía terminada (`rechazada`/`salido`/`expulsada`) a
  invitación pendiente fresca para reinvitar manualmente.
  """
  def reinvite_changeset(membership) do
    change(membership, %{
      status: "pendiente",
      user_id: nil,
      joined_at: nil,
      wishlist: nil,
      secret_color: nil
    })
    |> validate_inclusion(:status, @statuses)
  end

  @doc """
  Changeset de transición de estado genérico (usado por el contexto para
  expulsar, salir, caducar…).
  """
  def status_changeset(membership, status) when status in @statuses do
    change(membership, %{status: status})
  end

  @doc """
  Changeset de la wishlist propia (SPEC 10): texto libre opcional.
  """
  def wishlist_changeset(membership, attrs) do
    cast(membership, attrs, [:wishlist])
    |> update_change(:wishlist, &trim_optional/1)
    # Sin message: custom — el límite viaja como %{count} y así se traduce
    # (es.po: "debe tener como máximo %{count} caracteres").
    |> validate_length(:wishlist, max: @max_wishlist_length)
  end

  @doc """
  Fija el color secreto asignado por el sorteo (solo modalidad ciega).
  """
  def secret_color_changeset(membership, color) do
    change(membership, %{secret_color: color})
  end

  @doc """
  Normaliza un email: sin espacios y en minúsculas (SPEC 2.1).
  """
  def normalize_email(email) when is_binary(email) do
    email |> String.trim() |> String.downcase()
  end

  def normalize_email(other), do: other

  defp trim_optional(nil), do: nil

  defp trim_optional(text) when is_binary(text), do: String.trim(text)
end
