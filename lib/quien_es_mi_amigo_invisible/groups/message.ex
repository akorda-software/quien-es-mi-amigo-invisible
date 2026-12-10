defmodule QuienEsMiAmigoInvisible.Groups.Message do
  @moduledoc """
  Mensaje de chat (SPEC sección 9): solo texto, sin editar ni borrar.

  `role` distingue mensajes de usuario (`"user"`, con
  `sender_membership_id`) de mensajes de sistema (`"system"`, autor
  interno: sorteo, reasignación, cambio de fecha). El `sender_membership_id`
  es un dato interno: los DTO públicos del contexto **nunca** lo exponen.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @roles ~w(user system)
  @max_body_length 2000

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "messages" do
    field :conversation_id, :binary_id
    field :role, :string
    field :sender_membership_id, :binary_id
    # Cifrado en reposo (Vault): en el código es un string normal.
    field :body, QuienEsMiAmigoInvisible.Encrypted.Text

    timestamps(type: :utc_datetime_usec)
  end

  @doc """
  Changeset de mensaje de usuario: el emisor lo fija el contexto.
  """
  def user_changeset(message, attrs) do
    cast(message, attrs, [:body])
    |> update_change(:body, &String.trim/1)
    |> validate_required([:body], message: "no puede estar vacío")
    # Sin message: custom — el límite viaja como %{count} y así se traduce
    # (es.po: "debe tener como máximo %{count} caracteres").
    |> validate_length(:body, max: @max_body_length)
    |> validate_inclusion(:role, @roles)
  end

  @doc """
  Changeset de mensaje de sistema (sin emisor).
  """
  def system_changeset(message, conversation_id, body) do
    change(message, %{conversation_id: conversation_id, role: "system", body: body})
    |> validate_required([:conversation_id, :body], message: "no puede estar vacío")
    |> validate_length(:body, max: @max_body_length)
  end
end
