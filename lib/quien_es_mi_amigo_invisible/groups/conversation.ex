defmodule QuienEsMiAmigoInvisible.Groups.Conversation do
  @moduledoc """
  Conversación = asignación `giver_membership → receiver_membership`
  (SPEC secciones 6.4 y 9).

  Invariantes de base de datos:

    * `giver != receiver` (CHECK).
    * Un índice único **parcial** por miembralía como giver activo y otro
      como receiver activo: cada participante tiene exactamente una
      conversación activa por lado. Las conversaciones cerradas por
      reparación no ocupan hueco.
    * Ambas membresías pertenecen al mismo grupo (FKs compuestas).
  """

  use Ecto.Schema
  import Ecto.Changeset

  @statuses ~w(active closed)

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "conversations" do
    field :group_id, :binary_id
    field :giver_membership_id, :binary_id
    field :receiver_membership_id, :binary_id
    field :status, :string, default: "active"
    field :closed_reason, :string
    # Última lectura de cada lado (la fija el contexto al abrir el chat).
    field :giver_last_read_at, :utc_datetime_usec
    field :receiver_last_read_at, :utc_datetime_usec
    # Último aviso push que sonó a cada lado (antispam, ver
    # `Groups.Inbox.claim_push_notification/2`).
    field :giver_pushed_at, :utc_datetime_usec
    field :receiver_pushed_at, :utc_datetime_usec

    timestamps(type: :utc_datetime)
  end

  @doc """
  Changeset de creación de una asignación (la crea el sorteo o la
  reparación de cadena, siempre dentro del contexto).
  """
  def changeset(conversation, attrs) do
    change(conversation, Map.new(attrs))
    |> validate_required([:group_id, :giver_membership_id, :receiver_membership_id])
    |> validate_inclusion(:status, @statuses)
    |> validate_no_self()
    |> unique_constraint(:giver_membership_id,
      name: :conversations_one_active_giver,
      message: "este participante ya tiene una conversación activa como giver"
    )
    |> unique_constraint(:receiver_membership_id,
      name: :conversations_one_active_receiver,
      message: "este participante ya tiene una conversación activa como receiver"
    )
    |> check_constraint(:receiver_membership_id,
      name: :conversations_no_self,
      message: "un participante no puede regalarse a sí mismo"
    )
  end

  @doc """
  Lado de una membresía en la conversación: `:giving` (regala) o
  `:receiving` (recibe).
  """
  def side(%__MODULE__{giver_membership_id: id}, id), do: :giving
  def side(%__MODULE__{receiver_membership_id: id}, id), do: :receiving

  @doc "Membresía de la otra persona, vista desde `membership_id`."
  def peer_membership_id(%__MODULE__{} = conversation, membership_id) do
    case side(conversation, membership_id) do
      :giving -> conversation.receiver_membership_id
      :receiving -> conversation.giver_membership_id
    end
  end

  @doc "Campo de última lectura de un lado."
  def read_field(:giving), do: :giver_last_read_at
  def read_field(:receiving), do: :receiver_last_read_at

  @doc "Campo del último aviso push de un lado."
  def pushed_field(:giving), do: :giver_pushed_at
  def pushed_field(:receiving), do: :receiver_pushed_at

  defp validate_no_self(changeset) do
    giver = get_field(changeset, :giver_membership_id)
    receiver = get_field(changeset, :receiver_membership_id)

    if giver && giver == receiver do
      add_error(
        changeset,
        :receiver_membership_id,
        "un participante no puede regalarse a sí mismo"
      )
    else
      changeset
    end
  end
end
