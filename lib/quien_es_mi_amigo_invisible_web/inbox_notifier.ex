defmodule QuienEsMiAmigoInvisibleWeb.InboxNotifier do
  @moduledoc """
  Avisos de chat en cualquier pantalla con sesión (`on_mount` del
  `live_session :require_authenticated_user`).

    * Asigna `@inbox_unread` (mensajes sin leer en todos los chats) para
      el render inicial del contador de la cabecera.
    * Conectado, se suscribe a la bandeja del usuario
      (`Groups.subscribe_inbox/1`) y engancha un `handle_info`:
      - mensaje nuevo de la otra persona → toast con enlace al chat
        (flash `:chat`), salvo que ya estés dentro de ese chat, en cuyo
        caso se marca como leído;
      - cualquier aviso → recalcula el contador y lo empuja al cliente
        (`inbox:unread`), porque la cabecera vive en el layout raíz y
        LiveView no la repinta.
    * Informa a `Push` de si la pantalla se está mirando
      (`Push.track_presence/2`) con el evento `inbox:visibility` del hook
      `InboxVisibility`: pestaña visible, ventana con foco y chat abierto,
      repetido cada pocos segundos. Mientras se mire no se envían
      notificaciones del navegador; minimizada, sin foco o sin avisos
      recientes (móvil congelado), sí.
    * Los avisos se consumen aquí (`:halt`), salvo en las vistas que
      asignan `inbox_listener?: true` (la bandeja), que también los
      reciben en su propio `handle_info`.
  """

  use Gettext, backend: QuienEsMiAmigoInvisibleWeb.Gettext

  import Phoenix.LiveView
  import Phoenix.Component, only: [assign: 3]

  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisible.Push
  alias QuienEsMiAmigoInvisibleWeb.ConversationLive
  alias QuienEsMiAmigoInvisibleWeb.GroupComponents

  @preview_length 90

  def on_mount(:default, _params, _session, socket) do
    case socket.assigns[:current_scope] do
      %{user: %{}} = scope ->
        socket = assign(socket, :inbox_unread, Groups.count_unread_messages(scope))

        socket =
          if connected?(socket) do
            Groups.subscribe_inbox(scope)
            # Recién abierta se da por mirada (aquí ya sale el toast). El hook
            # InboxVisibility confirma enseguida y avisa de cada cambio.
            Push.track_presence(scope.user.id, %{visible: true, focused: true})

            socket
            |> assign(:inbox_visible?, true)
            |> assign(:inbox_seen_at, System.monotonic_time(:second))
            |> attach_hook(:inbox_notifier, :handle_info, &handle_inbox/2)
            |> attach_hook(:inbox_visibility, :handle_event, &handle_visibility/3)
            |> push_event("inbox:unread", %{count: socket.assigns.inbox_unread})
          else
            socket
          end

        {:cont, socket}

      _ ->
        {:cont, socket}
    end
  end

  # Estado de la pestaña (hook InboxVisibility de Layouts): en cada cambio
  # y cada pocos segundos mientras se ve, para que la presencia no caduque.
  defp handle_visibility("inbox:visibility", %{"visible" => visible} = params, socket)
       when is_boolean(visible) do
    focused = params["focused"] != false and visible

    Push.track_presence(socket.assigns.current_scope.user.id, %{
      visible: visible,
      focused: focused,
      conversation_id: viewed_conversation_id(socket)
    })

    socket =
      if visible and not socket.assigns.inbox_visible? do
        mark_viewed_conversation_read(socket)
        push_unread(socket)
      else
        socket
      end

    {:halt,
     socket
     |> assign(:inbox_visible?, visible)
     |> assign(:inbox_seen_at, System.monotonic_time(:second))}
  end

  defp handle_visibility(_event, _params, socket), do: {:cont, socket}

  # Al volver a la pestaña con un chat abierto, lo que llegó mientras
  # estaba en segundo plano ya se está viendo.
  defp mark_viewed_conversation_read(socket) do
    if id = viewed_conversation_id(socket) do
      Groups.mark_conversation_read(socket.assigns.current_scope, id)
    end
  end

  defp viewed_conversation_id(socket) do
    case {socket.view, socket.assigns[:conversation]} do
      {ConversationLive, %{id: id}} -> id
      _ -> nil
    end
  end

  @doc """
  ¿Se está viendo esta pantalla ahora mismo? Pestaña visible según el
  último aviso del hook, y ese aviso es reciente (un móvil congelado deja
  de enviarlos). Lo usa `ConversationLive` para marcar como leído.
  """
  def watching?(socket) do
    socket.assigns[:inbox_visible?] == true and
      Push.presence_fresh?(socket.assigns[:inbox_seen_at])
  end

  # Lo que escribo yo (en esta u otra pestaña) no cambia mi contador ni
  # merece aviso; solo lo recibe la bandeja si está abierta.
  defp handle_inbox({:inbox, :message_created, %{sender_user_id: sender}}, socket)
       when sender == socket.assigns.current_scope.user.id do
    pass_on(socket)
  end

  defp handle_inbox({:inbox, :message_created, %{conversation_id: id}}, socket) do
    socket =
      cond do
        # Dentro de ese chat: sin toast. Lo marca como leído ConversationLive
        # (solo si se está viendo); el aviso :read actualiza el contador.
        viewing?(socket, id) ->
          socket

        entry = incoming_entry(socket.assigns.current_scope, id) ->
          put_flash(socket, :chat, toast(entry))

        true ->
          socket
      end

    pass_on(push_unread(socket))
  end

  defp handle_inbox({:inbox, _event, _meta}, socket) do
    pass_on(push_unread(socket))
  end

  defp handle_inbox(_other, socket), do: {:cont, socket}

  # Solo avisamos de lo que escribe la otra persona.
  defp incoming_entry(scope, id) do
    case Groups.list_inbox(scope, only: id) do
      [%{last_message: %{mine?: false, role: "user"}} = entry] -> entry
      _ -> nil
    end
  end

  defp viewing?(socket, id) do
    socket.view == ConversationLive and match?(%{id: ^id}, socket.assigns[:conversation])
  end

  defp pass_on(socket) do
    if socket.assigns[:inbox_listener?], do: {:cont, socket}, else: {:halt, socket}
  end

  defp push_unread(socket) do
    count = Groups.count_unread_messages(socket.assigns.current_scope)

    socket
    |> assign(:inbox_unread, count)
    |> push_event("inbox:unread", %{count: count})
  end

  defp toast(entry) do
    %{
      "conversation_id" => entry.id,
      "who" => GroupComponents.chat_peer_text(entry),
      "group" => entry.group_name,
      "body" => GroupComponents.chat_preview(entry.last_message.body, @preview_length)
    }
  end
end
