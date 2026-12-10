defmodule QuienEsMiAmigoInvisible.Groups.Chat do
  @moduledoc """
  Chats anónimos giver ↔ receiver (SPEC 9): vista autorizada de una
  conversación, historial paginado y envío de mensajes.

  Se usa a través de `QuienEsMiAmigoInvisible.Groups` (fachada pública);
  la documentación de cada función está aquí.
  """

  import Ecto.Query
  import QuienEsMiAmigoInvisible.Groups.Tx, only: [with_group_lock: 3, cast_uuid: 1]

  alias Ecto.Changeset
  alias QuienEsMiAmigoInvisible.Accounts.Scope
  alias QuienEsMiAmigoInvisible.Accounts.User
  alias QuienEsMiAmigoInvisible.Groups.Conversation
  alias QuienEsMiAmigoInvisible.Groups.Group
  alias QuienEsMiAmigoInvisible.Groups.Membership
  alias QuienEsMiAmigoInvisible.Groups.Message
  alias QuienEsMiAmigoInvisible.Repo

  @message_page_size 30

  @doc """
  Vista autorizada de una conversación (SPEC 9 y 8.3).

  Solo participantes (giver o receiver) con membresía aceptada; el resto
  recibe `{:error, :not_found}`. El DTO se adapta al lado y modalidad:

    * lado `:giving`: nombre del destinatario en clásica, color en ciega,
      y su wishlist si la wishlist está activada. **Solo en conversaciones
      activas**: las cerradas devuelven `peer: nil` (no se expone el
      nombre/color/wishlist actuales del antiguo receiver).
    * lado `:receiving`: `peer: nil` ("Tu amigo invisible", nunca
      identifica al emisor).
    * `own_color`: color propio en ciega (para la recogida del regalo).
    * conversaciones cerradas por abandono: historial legible para los
      supervivientes (`can_send?: false`); el salido/expulsado no accede.
    * grupo archivado: solo lectura (`can_send?: false`; suposición: el
      archivado congela el juego pero conserva los chats legibles).
  """
  def get_conversation(%Scope{user: %User{} = user}, conversation_id) do
    with {:ok, %{conversation: conversation, group: group, me: me}} <-
           authorize(user, conversation_id) do
      side = Conversation.side(conversation, me.id)

      {:ok,
       %{
         id: conversation.id,
         group_id: group.id,
         side: side,
         status: conversation.status,
         closed_reason: conversation.closed_reason,
         can_send?: can_send?(conversation, group),
         own_color: if(group.mode == "ciega", do: me.secret_color),
         peer: peer(conversation, group, side),
         group:
           Map.take(group, [
             :name,
             :mode,
             :status,
             :budget_enabled,
             :budget_amount,
             :budget_currency,
             :date_enabled,
             :exchange_date,
             :exchange_place,
             :wishlist_enabled
           ])
       }}
    end
  end

  # Solo quien regala, y solo en conversaciones activas, sabe a quién.
  defp peer(%Conversation{status: "active"} = conversation, group, :giving) do
    receiver =
      Repo.one(
        from m in Membership,
          left_join: u in User,
          on: u.id == m.user_id,
          where: m.id == ^conversation.receiver_membership_id,
          select: %{
            name: u.name,
            secret_color: m.secret_color,
            wishlist: m.wishlist
          }
      )

    %{
      name: if(group.mode == "clasica", do: receiver.name),
      color: if(group.mode == "ciega", do: receiver.secret_color),
      wishlist: if(group.wishlist_enabled, do: receiver.wishlist)
    }
  end

  defp peer(_conversation, _group, _side), do: nil

  @doc false
  def can_send?(%Conversation{} = conversation, %Group{} = group) do
    conversation.status == "active" and is_nil(group.archived_at) and group.status == "sorteado"
  end

  @doc """
  Historial paginado de una conversación (SPEC 9.2): los últimos
  #{@message_page_size} mensajes en orden cronológico.

  `before_id` (ID del mensaje visible más antiguo) pagina hacia atrás.
  Devuelve `{:ok, %{messages: [dto], has_more?: boolean}}` con dtos
  `%{id, role, body, inserted_at, mine?}` — sin IDs de autor: el
  booleano `mine?` es lo único que distingue emisor de receptor y los
  mensajes de sistema llevan `mine?: false`.
  """
  def list_messages(%Scope{user: %User{} = user}, conversation_id, opts \\ []) do
    with {:ok, %{conversation: conversation, me: me}} <- authorize(user, conversation_id),
         {:ok, query} <- page_query(conversation, opts[:before_id]) do
      messages = Repo.all(query)
      has_more? = length(messages) > @message_page_size

      {:ok,
       %{
         messages:
           messages
           |> Enum.take(@message_page_size)
           |> Enum.reverse()
           |> Enum.map(&message_dto(&1, me.id)),
         has_more?: has_more?
       }}
    end
  end

  # Una más de la página para saber si quedan anteriores. Cursor por
  # (inserted_at, id), servido por el índice messages(conversation_id,
  # inserted_at, id).
  defp page_query(conversation, before_id) do
    base =
      from msg in Message,
        where: msg.conversation_id == ^conversation.id,
        order_by: [desc: msg.inserted_at, desc: msg.id],
        limit: ^(@message_page_size + 1)

    case before_id do
      nil ->
        {:ok, base}

      before_id ->
        with {:ok, before_id} <- cast_uuid(before_id),
             %Message{conversation_id: cid, inserted_at: ts} when cid == conversation.id <-
               Repo.get(Message, before_id) do
          {:ok,
           where(
             base,
             [msg],
             msg.inserted_at < ^ts or (msg.inserted_at == ^ts and msg.id < ^before_id)
           )}
        else
          _ -> {:error, :invalid_cursor}
        end
    end
  end

  @doc """
  Un mensaje concreto de una conversación, con las mismas reglas que
  `list_messages/3` (para insertar en vivo el que acaba de llegar sin
  recargar la página entera). `{:ok, dto}` o `{:error, :not_found}`.
  """
  def get_message(%Scope{user: %User{} = user}, conversation_id, message_id) do
    with {:ok, %{conversation: conversation, me: me}} <- authorize(user, conversation_id),
         {:ok, message_id} <- cast_uuid(message_id),
         %Message{} = message <-
           Repo.get_by(Message, id: message_id, conversation_id: conversation.id) do
      {:ok, message_dto(message, me.id)}
    else
      _ -> {:error, :not_found}
    end
  end

  @doc false
  # DTO de mensaje visto por `membership_id`: sin autor, solo `mine?`.
  def message_dto(message, membership_id) do
    %{
      id: message.id,
      role: message.role,
      body: message.body,
      inserted_at: message.inserted_at,
      mine?: message.role == "user" and message.sender_membership_id == membership_id
    }
  end

  @doc """
  Envía un mensaje de texto a una conversación activa (SPEC 9.2).

  Solo participantes con membresía aceptada; máximo 2000 caracteres;
  sin editar ni borrar. En conversaciones cerradas por abandono devuelve
  `{:error, :conversation_closed}` (solo lectura para supervivientes).

  Bloquea el grupo en modo compartido (`FOR SHARE`): los mensajes de un
  grupo no se esperan entre sí, pero sí a cualquier mutación del grupo
  (expulsión, reparación de cadena…), que los ve antes o después.

  Tras el commit emite `{:message_created, %{conversation_id, message_id}}`
  en el topic del grupo, `{:inbox, :message_created, meta}` en la bandeja
  de ambos participantes (con `sender_user_id`) y el push a la otra persona.
  """
  def send_message(%Scope{user: %User{} = user}, conversation_id, attrs) when is_map(attrs) do
    with {:ok, conversation_id} <- cast_uuid(conversation_id),
         group_id when is_binary(group_id) <-
           Repo.one(from c in Conversation, where: c.id == ^conversation_id, select: c.group_id) do
      with_group_lock(
        group_id,
        fn group -> insert_message(group, user, conversation_id, attrs) end,
        lock: "FOR SHARE"
      )
    else
      _ -> {:error, :not_found}
    end
  end

  defp insert_message(group, user, conversation_id, attrs) do
    case participant(user, conversation_id) do
      nil ->
        Repo.rollback(:not_found)

      {conversation, me, peer_user_id} ->
        cond do
          conversation.status != "active" -> Repo.rollback(:conversation_closed)
          group.archived_at != nil -> Repo.rollback(:group_archived)
          group.status != "sorteado" -> Repo.rollback(:group_cancelled)
          true -> do_insert_message(conversation, me, user, peer_user_id, attrs)
        end
    end
  end

  defp do_insert_message(conversation, me, user, peer_user_id, attrs) do
    changeset =
      %Message{}
      |> Changeset.change(
        conversation_id: conversation.id,
        role: "user",
        sender_membership_id: me.id
      )
      |> Message.user_changeset(attrs)

    case Repo.insert(changeset) do
      {:ok, message} ->
        meta = %{conversation_id: conversation.id, message_id: message.id}
        recipients = Enum.reject([user.id, peer_user_id], &is_nil/1)

        events =
          [
            {:message_created, meta},
            {:inbox, recipients, :message_created, Map.put(meta, :sender_user_id, user.id)}
          ] ++ if(peer_user_id, do: [{:push, peer_user_id, conversation.id}], else: [])

        {:ok, message_dto(message, me.id), events}

      {:error, changeset} ->
        Repo.rollback(changeset)
    end
  end

  # Conversación, mi membresía y la cuenta de la otra persona (si sigue
  # aceptada) en una sola consulta.
  defp participant(user, conversation_id) do
    Repo.one(
      from c in Conversation,
        join: me in Membership,
        on:
          me.group_id == c.group_id and me.user_id == ^user.id and me.status == "aceptada" and
            (me.id == c.giver_membership_id or me.id == c.receiver_membership_id),
        left_join: peer in Membership,
        on:
          peer.status == "aceptada" and
            ((c.giver_membership_id == me.id and peer.id == c.receiver_membership_id) or
               (c.receiver_membership_id == me.id and peer.id == c.giver_membership_id)),
        where: c.id == ^conversation_id,
        select: {c, me, peer.user_id}
    )
  end

  @doc false
  # Conversación, grupo y membresía aceptada del usuario en ella (una sola
  # consulta), o `{:error, :not_found}` sin revelar si existe.
  def authorize(%User{} = user, conversation_id) do
    with {:ok, conversation_id} <- cast_uuid(conversation_id),
         %{} = found <-
           Repo.one(
             from c in Conversation,
               join: g in Group,
               on: g.id == c.group_id,
               join: me in Membership,
               on:
                 me.group_id == c.group_id and me.user_id == ^user.id and
                   me.status == "aceptada" and
                   (me.id == c.giver_membership_id or me.id == c.receiver_membership_id),
               where: c.id == ^conversation_id,
               select: %{conversation: c, group: g, me: me}
           ) do
      {:ok, found}
    else
      _ -> {:error, :not_found}
    end
  end
end
