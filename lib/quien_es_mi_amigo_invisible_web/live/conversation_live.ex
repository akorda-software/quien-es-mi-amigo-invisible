defmodule QuienEsMiAmigoInvisibleWeb.ConversationLive do
  @moduledoc """
  Vista de una conversación anónima (SPEC 8.3 y 9).

    * Título según lado y modalidad: nombre (clásica, dando), color
      (ciega, dando) o "Tu amigo invisible" (recibiendo).
    * Historial persistente paginado hacia atrás con stream.
    * Envío en tiempo real vía PubSub; cada cliente recarga con sus
      propios permisos ante cualquier evento del grupo.
    * Sin nombres, emails, avatares ni IDs de emisor: solo `mine?`,
      la hora y mensajes de sistema diferenciados.
  """

  use QuienEsMiAmigoInvisibleWeb, :live_view

  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisibleWeb.GroupComponents, as: GC
  alias QuienEsMiAmigoInvisibleWeb.InboxNotifier

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div id="conversation-page" class="stack-lg" data-conversation-id={@conversation.id}>
        <header class="page-header page-header--split mb-0">
          <div class="page-header__copy">
            <.link navigate={~p"/chats"} class="back-link" id="back-to-chats">
              <.icon name="hero-arrow-left" class="size-4" /> {gettext("Tus chats")}
            </.link>
            <p class="chat-context" id="conversation-context">
              <.link
                navigate={~p"/groups/#{@conversation.group_id}"}
                class="chat-context__group"
                id="conversation-group"
                title={@conversation.group.name}
              >
                <.icon name="hero-user-group-mini" class="size-4 shrink-0" />
                <span class="chat-context__group-name">{@conversation.group.name}</span>
              </.link>
              <span class={["chat-context__role", "chat-context__role--#{@conversation.side}"]}>
                {GC.chat_role_label(@conversation.side)}
              </span>
            </p>
            <h1
              class={["page-header__title", GC.fit_class(title_text(@conversation), 20)]}
              id="conversation-title"
            >
              <GC.chat_title chat={chat_labels(@conversation)} />
            </h1>
            <p class="page-header__lede">
              <%= if @conversation.side == :receiving do %>
                {gettext("No sabrás quién te escribe: pide y suelta pistas aquí.")}
              <% else %>
                {gettext("Anónimo para la otra persona hasta el día del intercambio.")}
              <% end %>
            </p>
            <GC.group_meta group={@conversation.group} />
          </div>

          <div :if={@conversation.own_color} class="page-header__actions own-color-pickup">
            <span>{gettext("Recoge con tu color")}</span>
            <GC.color_chip label={@conversation.own_color} size="lg" />
          </div>
        </header>

        <section class="surface chat-card" id="chat-card">
          <div
            :if={@conversation.status == "closed"}
            class="alert alert-info"
            id="conversation-closed"
            role="status"
          >
            <.icon name="hero-lock-closed" class="size-5 shrink-0" />
            <p class="m-0 text-sm">
              {gettext("Conversación cerrada por un abandono: queda como historial de solo lectura.")}
            </p>
          </div>

          <button
            :if={@has_more}
            id="load-older"
            phx-click="load-older"
            class="btn btn-ghost btn-sm button button--ghost self-center text-ink-soft"
          >
            <.icon name="hero-chevron-double-up" class="size-4" /> {gettext(
              "Cargar mensajes anteriores"
            )}
          </button>

          <ul
            class="list flex flex-col gap-2"
            id="messages"
            phx-update="stream"
            phx-hook=".ChatScroll"
            data-conversation-messages
          >
            <li :for={{dom_id, message} <- @streams.messages} id={dom_id} class="list-none">
              <%= if message.role == "system" do %>
                <div class="flex justify-center py-2" data-role="system-message">
                  <span class="chat-system">
                    <.icon name="hero-sparkles" class="size-3.5 text-clay" /> {message.body}
                  </span>
                </div>
              <% else %>
                <div class={[
                  "flex",
                  message.mine? && "justify-end",
                  not message.mine? && "justify-start"
                ]}>
                  <div
                    class="chat-bubble flex gap-2.5 items-end max-w-[85%] px-4 py-2.5 text-ink"
                    data-role="chat-message"
                    data-mine={to_string(message.mine?)}
                  >
                    <%!-- Sin nombre, avatar ni email: el anonimato es el juego --%>
                    <span class="whitespace-pre-wrap break-words text-[0.95rem] leading-relaxed">{message.body}</span>
                    <GC.local_time
                      id={"#{dom_id}-time"}
                      at={message.inserted_at}
                      class="text-[0.7rem] text-ink-soft tabular-nums shrink-0 translate-y-0.5"
                    />
                  </div>
                </div>
              <% end %>
            </li>
          </ul>
        </section>

        <section :if={@conversation.can_send?} class="composer" id="message-form-card">
          <.form
            for={@message_form}
            id="message-form"
            phx-submit="send"
            phx-hook="ResetForm"
          >
            <div class="composer__box">
              <.input
                field={@message_form[:body]}
                type="textarea"
                rows="1"
                label={gettext("Mensaje")}
                placeholder={gettext("Escribe sin dar nombres…")}
                maxlength="2000"
                phx-debounce="blur"
                phx-hook=".ChatComposer"
              />
              <button
                type="submit"
                id="send-message"
                class="btn btn-primary composer__send"
                aria-label={gettext("Enviar")}
              >
                <.icon name="hero-paper-airplane" class="size-4" />
                <span class="composer__send-label">{gettext("Enviar")}</span>
              </button>
            </div>
            <p class="composer__hint">
              {gettext("Intro para enviar · Mayús + Intro para otra línea")}
            </p>
          </.form>
        </section>

        <section
          :if={
            @conversation.side == :giving and is_map(@conversation.peer) and
              @conversation.group.wishlist_enabled and @conversation.peer.wishlist
          }
          class="note-card stack"
          id="peer-wishlist"
        >
          <h2 class="section-heading cluster gap-2">
            <.icon name="hero-gift" class="size-5 text-clay" /> {gettext("Wishlist de quien te toca")}
          </h2>
          <p class="m-0 leading-relaxed whitespace-pre-wrap text-ink-soft">
            {@conversation.peer.wishlist}
          </p>
        </section>
      </div>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".ChatScroll">
        export default {
          mounted() {
            this.toBottom("instant")
            // Al entrar navegando (desde la bandeja, un grupo o el toast),
            // LiveView hace scroll arriba del todo en el frame siguiente a
            // montar: al terminar la navegación volvemos a bajar al final.
            this.onLoaded = () => requestAnimationFrame(() => this.toBottom("instant"))
            window.addEventListener("phx:page-loading-stop", this.onLoaded, {once: true})
            // "Cargar mensajes anteriores": el primer mensaje visible se queda
            // en su sitio y los anteriores aparecen encima (como WhatsApp).
            this.onOlder = e => {
              if(!e.target.closest("#load-older")){ return }
              const first = this.el.firstElementChild
              this.anchor = first && {el: first, top: first.getBoundingClientRect().top}
            }
            document.addEventListener("click", this.onOlder, true)
            this.observer = new MutationObserver(records => {
              if(this.anchor){
                const {el, top} = this.anchor
                this.anchor = null
                if(el.isConnected){
                  window.scrollBy({top: el.getBoundingClientRect().top - top, behavior: "instant"})
                }
                return
              }
              const last = this.el.lastElementChild
              const appended = records.some(r => Array.from(r.addedNodes).includes(last))
              if(!appended || !last){ return }
              const mine = last.querySelector("[data-mine=true]")
              const nearBottom = Math.abs(this.bottomTarget() - window.scrollY) < 320
              if(mine || nearBottom){ this.toBottom("smooth") }
            })
            this.observer.observe(this.el, {childList: true})
          },
          destroyed() {
            window.removeEventListener("phx:page-loading-stop", this.onLoaded)
            this.observer && this.observer.disconnect()
            document.removeEventListener("click", this.onOlder, true)
          },
          // "El final del chat" es la caja de escribir, no el final de la
          // página: debajo están la wishlist y el pie, que no son del chat.
          bottomTarget() {
            const card = document.getElementById("chat-card")
            const composer = document.getElementById("message-form-card")
            const below = composer ? composer.offsetHeight : 0
            const cardBottom = card.getBoundingClientRect().bottom + window.scrollY
            return Math.max(0, Math.round(cardBottom + below - window.innerHeight))
          },
          toBottom(behavior) {
            const reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches
            window.scrollTo({top: this.bottomTarget(), behavior: reduce ? "instant" : behavior})
          }
        }
      </script>
      <script :type={Phoenix.LiveView.ColocatedHook} name=".ChatComposer">
        export default {
          mounted() {
            this.el.addEventListener("keydown", e => {
              if(e.key !== "Enter" || e.shiftKey || e.isComposing){ return }
              if(!window.matchMedia("(pointer: fine)").matches){ return }
              e.preventDefault()
              if(this.el.value.trim() !== ""){ this.el.form.requestSubmit() }
            })
          }
        }
      </script>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: gettext("Chat"),
       conversation: nil,
       subscribed_group_id: nil,
       message_form: to_form(%{}, as: :message),
       has_more: false,
       oldest_message_id: nil
     )}
  end

  @impl true
  def handle_params(%{"id" => id}, _uri, socket) do
    case Groups.get_conversation(socket.assigns.current_scope, id) do
      {:ok, conversation} ->
        socket =
          if connected?(socket) do
            Groups.mark_conversation_read(socket.assigns.current_scope, conversation.id)
            subscribe_group(socket, conversation.group_id)
          else
            socket
          end

        {:noreply,
         socket
         |> assign(:page_title, gettext("Chat · %{group}", group: conversation.group.name))
         |> assign(:conversation, conversation)
         |> reload_messages()}

      {:error, _reason} ->
        # Amable y sin revelar existencia (SPEC 13.5).
        {:noreply,
         socket
         |> put_flash(:error, gettext("Esa conversación no existe o no te pertenece."))
         |> push_navigate(to: ~p"/dashboard")}
    end
  end

  @impl true
  def handle_event("send", %{"message" => %{"body" => body}}, socket) do
    case Groups.send_message(socket.assigns.current_scope, socket.assigns.conversation.id, %{
           "body" => body
         }) do
      {:ok, _message} ->
        {:noreply,
         socket
         |> assign(message_form: to_form(%{}, as: :message))
         |> push_event("reset-form", %{"form" => "message-form"})}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, message_form: to_form(changeset, as: :message))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, GC.error_label(reason))}
    end
  end

  def handle_event("load-older", _params, socket) do
    case socket.assigns.oldest_message_id do
      nil ->
        {:noreply, socket}

      oldest_id ->
        case Groups.list_messages(socket.assigns.current_scope, socket.assigns.conversation.id,
               before_id: oldest_id
             ) do
          {:ok, %{messages: []}} ->
            {:noreply, assign(socket, :has_more, false)}

          {:ok, %{messages: messages, has_more?: has_more}} ->
            {:noreply,
             socket
             |> assign(:has_more, has_more)
             |> assign(:oldest_message_id, oldest_id(messages))
             # Cada elemento se inserta en la posición 0 uno tras otro: se
             # pasan del más reciente al más antiguo para que queden en orden.
             |> stream(:messages, Enum.reverse(messages), at: 0)}

          {:error, _reason} ->
            {:noreply, socket}
        end
    end
  end

  @impl true
  def handle_info(
        {:groups, :message_created, _group_id, %{conversation_id: conversation_id} = meta},
        socket
      ) do
    if conversation_id == socket.assigns.conversation.id do
      # Único sitio donde se marca como leído lo que llega, y solo si se
      # está viendo: con la pestaña en segundo plano (móvil minimizado)
      # queda sin leer hasta volver (InboxNotifier).
      if InboxNotifier.watching?(socket) do
        Groups.mark_conversation_read(socket.assigns.current_scope, conversation_id)
      end

      {:noreply, insert_new_message(socket, meta[:message_id])}
    else
      {:noreply, socket}
    end
  end

  # Cualquier otro aviso (reasignación, expulsión, cambio de fecha,
  # wishlist…), también forjados o desconocidos: recargamos la conversación
  # con nuestros propios permisos. Los mensajes solo cambian con
  # :conversation_updated (mensajes de sistema); si no, se conserva el
  # historial ya cargado.
  def handle_info({:groups, event, _group_id, _meta}, socket) do
    case Groups.get_conversation(socket.assigns.current_scope, socket.assigns.conversation.id) do
      {:ok, conversation} ->
        socket = assign(socket, :conversation, conversation)
        {:noreply, if(event == :conversation_updated, do: reload_messages(socket), else: socket)}

      {:error, _reason} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Ya no tienes acceso a esta conversación."))
         |> push_navigate(to: ~p"/dashboard")}
    end
  end

  def handle_info(_other, socket) do
    {:noreply, socket}
  end

  # Cursor para "Cargar mensajes anteriores". Un chat recién sorteado
  # empieza vacío (sin mensaje de sistema), así que puede no haber ninguno.
  defp oldest_id([oldest | _]), do: oldest.id
  defp oldest_id([]), do: nil

  # El título comparte componente con la bandeja (mismas reglas de anonimato).
  # Longitud visible del titular, solo para ajustar su cuerpo.
  defp title_text(%{side: :giving, peer: %{name: name}}) when is_binary(name),
    do: "Regalas a " <> name

  defp title_text(_conversation), do: nil

  defp chat_labels(conversation) do
    peer = conversation.peer || %{}

    %{
      side: conversation.side,
      peer_name: peer[:name],
      peer_color: peer[:color]
    }
  end

  defp reload_messages(socket) do
    case Groups.list_messages(socket.assigns.current_scope, socket.assigns.conversation.id) do
      {:ok, %{messages: messages, has_more?: has_more}} ->
        socket
        |> assign(:has_more, has_more)
        |> assign(:oldest_message_id, oldest_id(messages))
        |> stream(:messages, messages, reset: true)

      {:error, _reason} ->
        socket
    end
  end

  # Solo el mensaje nuevo al final del stream (no la página entera).
  defp insert_new_message(socket, message_id) do
    case message_id &&
           Groups.get_message(
             socket.assigns.current_scope,
             socket.assigns.conversation.id,
             message_id
           ) do
      {:ok, message} -> stream_insert(socket, :messages, message)
      _ -> socket
    end
  end

  # Suscripción al grupo una sola vez por proceso (handle_params se repite
  # en cada patch).
  defp subscribe_group(socket, group_id) do
    if socket.assigns.subscribed_group_id == group_id do
      socket
    else
      Groups.subscribe(socket.assigns.current_scope, group_id)
      assign(socket, :subscribed_group_id, group_id)
    end
  end
end
