defmodule QuienEsMiAmigoInvisible.Groups.Inbox do
  @moduledoc """
  Bandeja de chats: todas las conversaciones del usuario, mensajes sin
  leer, marcas de lectura y la decisión de avisar por push.

  Se usa a través de `QuienEsMiAmigoInvisible.Groups` (fachada pública);
  la documentación de cada función está aquí.

  Todas las consultas parten de `my_conversations/1` (mis conversaciones
  con membresía aceptada) y cortan los mensajes por
  `messages(conversation_id, inserted_at, id)`: el coste depende de mis
  chats y de lo que no he leído, no del tamaño de los grupos.
  """

  import Ecto.Query
  import QuienEsMiAmigoInvisible.Groups.Tx, only: [cast_uuid: 1]

  alias QuienEsMiAmigoInvisible.Accounts.Scope
  alias QuienEsMiAmigoInvisible.Accounts.User
  alias QuienEsMiAmigoInvisible.Groups.Chat
  alias QuienEsMiAmigoInvisible.Groups.Conversation
  alias QuienEsMiAmigoInvisible.Groups.Events
  alias QuienEsMiAmigoInvisible.Groups.Group
  alias QuienEsMiAmigoInvisible.Groups.Membership
  alias QuienEsMiAmigoInvisible.Groups.Message
  alias QuienEsMiAmigoInvisible.Repo

  @pubsub QuienEsMiAmigoInvisible.PubSub
  # Push de chat: como mucho un aviso con sonido por minuto y chat.
  @push_alert_interval_seconds 60

  @doc """
  Bandeja de chats: todas las conversaciones del usuario en todos los
  grupos donde tiene membresía aceptada, de la más reciente a la más
  antigua (por último mensaje).

  Cada entrada es un DTO autorizado por consulta, con las mismas reglas
  de anonimato que `Groups.Chat.get_conversation/2`:

      %{id, group_id, group_name, group_mode, group_archived?, side, status, can_send?,
        peer_name, peer_color, unread_count, last_activity_at,
        last_message: %{body, role, inserted_at, mine?} | nil}

    * `peer_name` solo en clásica y `peer_color` solo en ciega, y solo
      del lado `:giving` en conversaciones activas. Del lado `:receiving`
      nunca se identifica al emisor.
    * `unread_count` cuenta los mensajes de la otra persona posteriores
      a tu última lectura (los de sistema no cuentan).

  `only: conversation_id` limita la consulta a esa conversación (para
  los avisos en vivo); devuelve igualmente una lista.
  """
  def list_inbox(%Scope{user: %User{} = user}, opts \\ []) do
    query =
      from [c, me] in my_conversations(user),
        join: g in Group,
        on: g.id == c.group_id,
        # Quien regala ve a su destinatario (solo en chats activos).
        left_join: peer in Membership,
        on:
          peer.id == c.receiver_membership_id and c.giver_membership_id == me.id and
            c.status == "active",
        left_join: peer_user in User,
        on: peer_user.id == peer.user_id,
        left_lateral_join: last in subquery(last_message()),
        on: true,
        left_lateral_join: unread in subquery(unread_count()),
        on: true,
        select: %{
          conversation: c,
          group: g,
          me_id: me.id,
          peer_name: peer_user.name,
          peer_color: peer.secret_color,
          last: last,
          unread: unread.count
        }

    query
    |> only(opts)
    |> Repo.all()
    |> Enum.map(&entry/1)
    |> Enum.sort_by(& &1.last_activity_at, {:desc, DateTime})
  end

  defp only(query, opts) do
    case Keyword.fetch(opts, :only) do
      {:ok, id} ->
        case cast_uuid(id) do
          {:ok, id} -> where(query, [c], c.id == ^id)
          _ -> where(query, false)
        end

      :error ->
        query
    end
  end

  defp entry(%{conversation: c, group: group, me_id: me_id, last: last} = row) do
    side = Conversation.side(c, me_id)
    giving? = side == :giving
    last = if last && last.id, do: last

    %{
      id: c.id,
      group_id: c.group_id,
      group_name: group.name,
      group_mode: group.mode,
      group_archived?: not is_nil(group.archived_at),
      side: side,
      status: c.status,
      can_send?: Chat.can_send?(c, group),
      peer_name: if(giving? and group.mode == "clasica", do: row.peer_name),
      peer_color: if(giving? and group.mode == "ciega", do: row.peer_color),
      unread_count: row.unread || 0,
      last_activity_at: (last && last.inserted_at) || c.inserted_at,
      last_message: last && Map.delete(Chat.message_dto(last, me_id), :id)
    }
  end

  @doc """
  Total de mensajes sin leer del usuario en todas sus conversaciones
  (contador de la cabecera).
  """
  def count_unread_messages(%Scope{user: %User{} = user}) do
    Repo.one(
      from [c, me] in my_conversations(user),
        join: m in Message,
        on: m.conversation_id == c.id,
        where: m.role == "user" and m.sender_membership_id != me.id,
        where:
          m.inserted_at >
            fragment(
              "COALESCE(CASE WHEN ? = ? THEN ? ELSE ? END, '-infinity'::timestamp)",
              c.giver_membership_id,
              me.id,
              c.giver_last_read_at,
              c.receiver_last_read_at
            ),
        select: count(m.id)
    )
  end

  @doc """
  Marca como leída una conversación para el lado del usuario, hasta el
  último mensaje de la otra persona (no hasta "ahora": un mensaje que se
  inserte a la vez no queda leído sin verse). Nunca hacia atrás.

  Si cambia algo, avisa a la bandeja del propio usuario
  (`{:inbox, :read, %{conversation_id: id}}`) para que sus otras
  pestañas actualicen el contador. Devuelve `:ok` o `{:error, :not_found}`.
  """
  def mark_conversation_read(%Scope{user: %User{} = user}, conversation_id) do
    with {:ok, %{conversation: conversation, me: me}} <- Chat.authorize(user, conversation_id) do
      field = conversation |> Conversation.side(me.id) |> Conversation.read_field()

      # Solo cuentan los mensajes de la otra persona: los tuyos no hay que
      # "leerlos" (y así enviar no escribe ni avisa a tus otras pestañas).
      latest =
        Repo.one(
          from m in Message,
            where:
              m.conversation_id == ^conversation.id and m.role == "user" and
                m.sender_membership_id != ^me.id,
            select: max(m.inserted_at)
        )

      # Nunca hacia atrás: dos pestañas marcando a la vez no pueden dejar
      # sin leer un mensaje ya leído.
      {updated, _} =
        if latest do
          Repo.update_all(
            from(c in Conversation,
              where:
                c.id == ^conversation.id and
                  (is_nil(field(c, ^field)) or field(c, ^field) < ^latest)
            ),
            set: [{field, latest}]
          )
        else
          {0, nil}
        end

      if updated == 1 do
        Events.broadcast_inbox([user.id], :read, %{conversation_id: conversation.id})
      end

      :ok
    end
  end

  @doc """
  Decide el aviso push de un mensaje nuevo para el lado del usuario.

  Si le queda algo sin leer en el chat devuelve `{:ok, entry, alert?}`
  (`entry`: DTO de `list_inbox/2`, con sus reglas de anonimato). Si no
  (el último mensaje es suyo o ya lo ha leído en otro dispositivo),
  `:skip`.

  `alert?` (antispam): el aviso suena si es el primero desde la última
  lectura o si el último que sonó fue hace un minuto o más; si no, se
  envía en silencio y solo actualiza el aviso del chat con el último
  mensaje. La marca (`*_pushed_at`) guarda la hora del último mensaje
  avisado con sonido, comparable con `*_last_read_at` (que también es
  hora de mensaje). La reserva es atómica (`UPDATE ... WHERE`), así que
  dos mensajes seguidos no suenan dos veces.
  """
  def claim_push_notification(%Scope{} = scope, conversation_id) do
    case list_inbox(scope, only: conversation_id) do
      [%{last_message: %{mine?: false}, unread_count: unread} = entry] when unread > 0 ->
        {:ok, entry, claim_alert(entry)}

      _ ->
        :skip
    end
  end

  defp claim_alert(entry) do
    pushed = Conversation.pushed_field(entry.side)
    read = Conversation.read_field(entry.side)
    latest = entry.last_message.inserted_at
    quiet_until = DateTime.add(latest, -@push_alert_interval_seconds, :second)

    {claimed, _} =
      Repo.update_all(
        from(c in Conversation,
          where:
            c.id == ^entry.id and
              (is_nil(field(c, ^pushed)) or
                 (not is_nil(field(c, ^read)) and field(c, ^pushed) <= field(c, ^read)) or
                 field(c, ^pushed) <= ^quiet_until)
        ),
        set: [{pushed, latest}]
      )

    claimed == 1
  end

  @doc """
  Suscribe el proceso actual a la bandeja del usuario. Llegan
  `{:inbox, :message_created | :read | :refresh, meta}`: solo IDs
  (`conversation_id`, y en `:message_created` también `message_id` y
  `sender_user_id`); el cliente recarga con `list_inbox/2` y sus propios
  permisos.
  """
  def subscribe_inbox(%Scope{user: %User{} = user}) do
    Phoenix.PubSub.subscribe(@pubsub, Events.inbox_topic(user.id))
  end

  # Mis conversaciones (lado giver o receiver) con membresía aceptada.
  # Bindings con nombre: :conversation y :me (para las subconsultas
  # laterales).
  defp my_conversations(%User{} = user) do
    from c in Conversation,
      as: :conversation,
      join: me in Membership,
      as: :me,
      on:
        me.group_id == c.group_id and me.user_id == ^user.id and me.status == "aceptada" and
          (me.id == c.giver_membership_id or me.id == c.receiver_membership_id)
  end

  defp last_message do
    from m in Message,
      where: m.conversation_id == parent_as(:conversation).id,
      order_by: [desc: m.inserted_at, desc: m.id],
      limit: 1,
      select: %{
        id: m.id,
        body: m.body,
        role: m.role,
        inserted_at: m.inserted_at,
        sender_membership_id: m.sender_membership_id
      }
  end

  # Mismo corte que count_unread_messages/1: última lectura de mi lado en
  # una sola expresión, para que Postgres la use como límite del índice.
  defp unread_count do
    from m in Message,
      where:
        m.conversation_id == parent_as(:conversation).id and m.role == "user" and
          m.sender_membership_id != parent_as(:me).id and
          m.inserted_at >
            fragment(
              "COALESCE(CASE WHEN ? = ? THEN ? ELSE ? END, '-infinity'::timestamp)",
              parent_as(:conversation).giver_membership_id,
              parent_as(:me).id,
              parent_as(:conversation).giver_last_read_at,
              parent_as(:conversation).receiver_last_read_at
            ),
      select: %{count: count(m.id)}
  end
end
