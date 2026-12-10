defmodule QuienEsMiAmigoInvisible.Groups.Events do
  @moduledoc false
  # Avisos tras el commit: PubSub del grupo, bandejas por usuario y push.
  #
  #   * `{:groups, evento, group_id, meta}` en `"groups:<id>"`.
  #   * `{:inbox, evento, meta}` en `"inbox:<user_id>"`.
  #
  # Solo IDs: cada cliente recarga con sus propios permisos.

  import Ecto.Query

  alias QuienEsMiAmigoInvisible.Groups.Membership
  alias QuienEsMiAmigoInvisible.Push
  alias QuienEsMiAmigoInvisible.Repo

  @pubsub QuienEsMiAmigoInvisible.PubSub

  # Eventos de grupo que cambian lo que muestra la bandeja (chats nuevos
  # tras el sorteo, reasignaciones, nombre/archivo del grupo, expulsiones,
  # un miembro que cambia su nombre): todas las cuentas con membresía en el
  # grupo recargan su bandeja.
  @inbox_refresh_events [
    :drawn,
    :conversation_updated,
    :access_revoked,
    :group_updated,
    :member_renamed
  ]

  def topic(group_id), do: "groups:#{group_id}"
  def inbox_topic(user_id), do: "inbox:#{user_id}"

  @doc """
  Emite los eventos de una transacción confirmada y devuelve `{:ok, value}`.
  Cualquier otro resultado pasa tal cual.

  Eventos: `evento` o `{evento, meta}` (topic del grupo),
  `{:inbox, user_ids, evento, meta}` y `{:push, user_id, conversation_id}`.
  """
  def emit({:ok, value, events}, group_id) when is_list(events) do
    Enum.each(events, fn
      event when is_atom(event) -> broadcast(group_id, event, %{})
      {event, meta} when is_atom(event) -> broadcast(group_id, event, Map.new(meta))
      {:inbox, user_ids, event, meta} -> broadcast_inbox(user_ids, event, Map.new(meta))
      {:push, user_id, conversation_id} -> Push.dispatch_new_message(user_id, conversation_id)
    end)

    maybe_refresh_inboxes(events, group_id)

    {:ok, value}
  end

  def emit(result, _group_id), do: result

  def broadcast(group_id, event, meta) do
    Phoenix.PubSub.broadcast(@pubsub, topic(group_id), {:groups, event, group_id, meta})
  end

  def broadcast_inbox(user_ids, event, meta) do
    Enum.each(user_ids, fn user_id ->
      Phoenix.PubSub.broadcast(@pubsub, inbox_topic(user_id), {:inbox, event, meta})
    end)
  end

  defp maybe_refresh_inboxes(events, group_id) do
    if Enum.any?(events, &(event_name(&1) in @inbox_refresh_events and refresh_inbox?(&1))) do
      Repo.all(
        from m in Membership,
          where: m.group_id == ^group_id and not is_nil(m.user_id),
          distinct: true,
          select: m.user_id
      )
      |> broadcast_inbox(:refresh, %{})
    end
  end

  defp event_name(event) when is_atom(event), do: event
  defp event_name(event) when is_tuple(event), do: elem(event, 0)

  # Un :group_updated que no toca nombre, archivo ni estado (p.ej. cambiar
  # el presupuesto) no cambia la bandeja: `inbox: false` en su meta.
  defp refresh_inbox?({_event, meta}) when is_map(meta) or is_list(meta),
    do: Access.get(meta, :inbox, true) != false

  defp refresh_inbox?(_event), do: true
end
