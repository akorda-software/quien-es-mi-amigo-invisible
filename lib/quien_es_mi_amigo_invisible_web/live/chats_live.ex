defmodule QuienEsMiAmigoInvisibleWeb.ChatsLive do
  @moduledoc """
  Bandeja de chats: todas las conversaciones del usuario en todos sus
  grupos, de la más reciente a la más antigua, con el grupo, el papel
  (a quién regalas / quién te regala), el último mensaje y los no leídos.

  Se recarga con cada aviso de bandeja (`inbox_listener?: true` hace que
  `InboxNotifier` le pase los `{:inbox, ...}` además de actualizar el
  contador de la cabecera).
  """

  use QuienEsMiAmigoInvisibleWeb, :live_view

  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisible.Push
  alias QuienEsMiAmigoInvisibleWeb.GroupComponents, as: GC

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        {gettext("Tus chats")}
        <:subtitle>
          {gettext("Todas tus conversaciones anónimas, de todos tus grupos.")}
        </:subtitle>
      </.header>

      <%!-- El estado vive en el hijo [data-push-card]: LiveView reescribe los
           data-* del contenedor ignorado al reconectar, no los de sus hijos. --%>
      <section
        :if={@push_public_key}
        id="push-toggle"
        phx-hook="PushToggle"
        phx-update="ignore"
        data-vapid-key={@push_public_key}
      >
        <div class="push-card" data-push-card data-state="loading">
          <span class="push-card__icon" aria-hidden="true">
            <.icon name="hero-bell-alert" class="size-5" />
          </span>
          <div class="push-card__copy" aria-live="polite">
            <p class="push-card__title">{gettext("Avisos con la app cerrada")}</p>
            <p data-show="loading off busy">
              {gettext(
                "Una notificación del navegador cuando te escriban y no tengas la app abierta. Si te escriben varios mensajes seguidos, suena como mucho una vez por minuto."
              )}
            </p>
            <p data-show="on">
              {gettext(
                "Activados en este navegador. Te avisaremos cuando te escriban y no tengas la app abierta."
              )}
            </p>
            <p data-show="denied">
              {gettext(
                "Has bloqueado las notificaciones de esta web. Puedes permitirlas en los ajustes del navegador (el icono junto a la dirección)."
              )}
            </p>
            <p data-show="ios">
              {gettext(
                "En iPhone y iPad: pulsa Compartir y «Añadir a pantalla de inicio», abre la web desde ese icono y activa aquí los avisos."
              )}
            </p>
            <p data-show="unsupported">
              {gettext("Este navegador no admite notificaciones.")}
            </p>
            <p data-show="error">
              {gettext("No se han podido activar. Inténtalo de nuevo.")}
            </p>
            <p
              id="push-test-note"
              class="push-card__note"
              data-push-note
              data-sending={gettext("Enviando un aviso de prueba…")}
              data-sent={
                gettext(
                  "Aviso enviado. Si no te aparece, revisa que las notificaciones de esta app o del navegador estén permitidas en los ajustes del móvil."
                )
              }
              data-failed={
                gettext("No se ha podido enviar el aviso. Desactívalos y vuelve a activarlos.")
              }
              hidden
            >
            </p>
          </div>
          <div class="push-card__actions">
            <button
              type="button"
              id="push-test-button"
              class="btn btn-sm btn-ghost push-card__test"
              data-push-test
              data-show="on"
            >
              {gettext("Probar")}
            </button>
            <button
              type="button"
              id="push-toggle-button"
              class="btn btn-sm push-card__action"
              data-push-action
            >
              <span data-show="loading off error">{gettext("Activar avisos")}</span>
              <span data-show="on">{gettext("Desactivar")}</span>
              <span data-show="busy">{gettext("Un momento…")}</span>
            </button>
          </div>
        </div>
      </section>

      <div id="chats" class="inbox" phx-update="stream">
        <div id="chats-empty" class="hidden only:block">
          <GC.empty_state
            id="chats-empty-state"
            icon="hero-chat-bubble-left-right"
            title={gettext("Aún no hay chats")}
          >
            {gettext(
              "Los chats aparecen cuando se hace el sorteo de un grupo: uno con quien te toca y otro con tu amigo invisible."
            )}
            <:actions>
              <.link navigate={~p"/dashboard"} class="btn btn-primary" id="chats-empty-groups">
                {gettext("Ver mis grupos")}
              </.link>
            </:actions>
          </GC.empty_state>
        </div>

        <.inbox_row :for={{dom_id, chat} <- @streams.chats} id={dom_id} chat={chat} />
      </div>

      <%!-- Grupos archivados: sus chats quedan de solo lectura, al final y
           apagados para que no se confundan con los que siguen vivos. --%>
      <section :if={@archived_count > 0} id="archived-chats-section" class="inbox-archived">
        <header class="inbox-archived__header">
          <h2 class="inbox-archived__heading">
            <.icon name="hero-archive-box" class="size-4" /> {gettext("Grupos archivados")}
          </h2>
          <p class="inbox-archived__note">
            {gettext("Solo lectura: estos chats ya no admiten mensajes nuevos.")}
          </p>
        </header>

        <div id="archived_chats" class="inbox" phx-update="stream">
          <.inbox_row
            :for={{dom_id, chat} <- @streams.archived_chats}
            id={dom_id}
            chat={chat}
          />
        </div>
      </section>
    </Layouts.app>
    """
  end

  attr :id, :string, required: true
  attr :chat, :map, required: true

  defp inbox_row(assigns) do
    ~H"""
    <.link
      id={@id}
      navigate={~p"/conversations/#{@chat.id}"}
      class={[
        "inbox-row",
        @chat.unread_count > 0 && "inbox-row--unread",
        @chat.status == "closed" && "inbox-row--closed",
        @chat.group_archived? && "inbox-row--archived"
      ]}
      data-side={@chat.side}
    >
      <span class={["inbox-row__icon", "inbox-row__icon--#{@chat.side}"]} aria-hidden="true">
        <.icon
          name={if @chat.side == :giving, do: "hero-gift", else: "hero-eye-slash"}
          class="size-5"
        />
      </span>

      <span class="inbox-row__main">
        <span class="inbox-row__meta">
          <span class="inbox-row__group" title={@chat.group_name}>{@chat.group_name}</span>
          <span class="inbox-row__role">{GC.chat_role_label(@chat.side)}</span>
        </span>
        <span class="inbox-row__title"><GC.chat_title chat={@chat} /></span>
        <span class="inbox-row__preview">
          <%= cond do %>
            <% is_nil(@chat.last_message) and @chat.group_archived? -> %>
              {gettext("Sin mensajes.")}
            <% is_nil(@chat.last_message) -> %>
              {gettext("Aún no hay mensajes. Rompe el hielo.")}
            <% @chat.last_message.mine? -> %>
              <span class="inbox-row__you">{gettext("Tú:")}</span> {@chat.last_message.body}
            <% true -> %>
              {@chat.last_message.body}
          <% end %>
        </span>
      </span>

      <span class="inbox-row__aside">
        <GC.local_time
          :if={@chat.last_message}
          id={"#{@id}-time"}
          at={@chat.last_message.inserted_at}
          format="auto"
        />
        <span
          :if={@chat.unread_count > 0}
          class="count-badge"
          aria-label={
            ngettext("%{count} mensaje sin leer", "%{count} mensajes sin leer", @chat.unread_count)
          }
        >
          {@chat.unread_count}
        </span>
        <span :if={@chat.group_archived?} class="inbox-row__closed inbox-row__archived">
          <.icon name="hero-archive-box" class="size-3" /> {gettext("Archivado")}
        </span>
        <span
          :if={@chat.status == "closed" and not @chat.group_archived?}
          class="inbox-row__closed"
        >
          {gettext("Cerrado")}
        </span>
      </span>
    </.link>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, gettext("Chats"))
     |> assign(:inbox_listener?, true)
     |> assign(:push_public_key, Push.enabled?() && Push.public_key())
     |> load_chats()}
  end

  @impl true
  def handle_event("push:subscribe", params, socket) when is_map(params) do
    case Push.subscribe(socket.assigns.current_scope, params, socket.assigns[:locale]) do
      {:ok, _subscription} -> {:reply, %{ok: true}, socket}
      {:error, _changeset} -> {:reply, %{ok: false}, socket}
    end
  end

  def handle_event("push:test", %{"endpoint" => endpoint}, socket) do
    ok? = Push.send_test(socket.assigns.current_scope, endpoint) == :ok
    {:reply, %{ok: ok?}, socket}
  end

  def handle_event("push:unsubscribe", %{"endpoint" => endpoint}, socket) do
    :ok = Push.unsubscribe(socket.assigns.current_scope, endpoint)
    {:reply, %{ok: true}, socket}
  end

  # Un mensaje nuevo sube su chat arriba; una lectura lo actualiza en su
  # sitio. Solo se consulta ese chat, no la bandeja entera.
  @impl true
  def handle_info({:inbox, :message_created, %{conversation_id: id}}, socket) do
    case Groups.list_inbox(socket.assigns.current_scope, only: id) do
      [chat] ->
        stream = stream_for(chat)
        {:noreply, socket |> stream_delete(stream, chat) |> stream_insert(stream, chat, at: 0)}

      [] ->
        {:noreply, socket}
    end
  end

  def handle_info({:inbox, :read, %{conversation_id: id}}, socket) do
    case Groups.list_inbox(socket.assigns.current_scope, only: id) do
      [chat] -> {:noreply, stream_insert(socket, stream_for(chat), chat)}
      [] -> {:noreply, socket}
    end
  end

  # :refresh (sorteo, reasignación, cambios del grupo) o desconocidos.
  def handle_info({:inbox, _event, _meta}, socket) do
    {:noreply, load_chats(socket)}
  end

  def handle_info(_other, socket), do: {:noreply, socket}

  # Los chats de grupos archivados van aparte, al final de la bandeja.
  defp load_chats(socket) do
    {archived, chats} =
      socket.assigns.current_scope
      |> Groups.list_inbox()
      |> Enum.split_with(& &1.group_archived?)

    socket
    |> assign(:archived_count, length(archived))
    |> stream(:chats, chats, reset: true)
    |> stream(:archived_chats, archived, reset: true)
  end

  defp stream_for(%{group_archived?: true}), do: :archived_chats
  defp stream_for(_chat), do: :chats
end
