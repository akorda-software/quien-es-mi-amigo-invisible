defmodule QuienEsMiAmigoInvisible.Groups.Exclusion do
  @moduledoc """
  Bloqueo direccional `A → B` = "A no puede regalar a B" (SPEC sección 5).

  Solo entre membresías aceptadas del **mismo grupo** (FKs compuestas con
  `group_id` en la BD) y solo pre-sorteo. `A → A` lo rechaza un CHECK de
  base de datos además de la validación del dominio.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "exclusions" do
    field :group_id, :binary_id
    field :giver_membership_id, :binary_id
    field :receiver_membership_id, :binary_id

    timestamps(type: :utc_datetime)
  end

  @doc """
  Changeset de creación: los tres IDs los fija el contexto tras validar
  membresías y coherencia de grupo.
  """
  def changeset(exclusion, attrs) do
    change(exclusion, Map.new(attrs))
    |> validate_required([:group_id, :giver_membership_id, :receiver_membership_id])
    |> validate_no_self()
    |> unique_constraint(:giver_membership_id,
      name: :exclusions_group_id_giver_membership_id_receiv_index,
      message: "ese bloqueo ya existe"
    )
    |> check_constraint(:receiver_membership_id,
      name: :exclusions_no_self,
      message: "no se puede bloquear a la misma persona (A → A)"
    )
  end

  defp validate_no_self(changeset) do
    giver = get_field(changeset, :giver_membership_id)
    receiver = get_field(changeset, :receiver_membership_id)

    if giver && giver == receiver do
      add_error(
        changeset,
        :receiver_membership_id,
        "no puede bloquear a la misma persona (A → A)"
      )
    else
      changeset
    end
  end
end
