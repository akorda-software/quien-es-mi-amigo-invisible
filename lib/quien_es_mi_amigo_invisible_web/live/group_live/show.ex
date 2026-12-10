defmodule QuienEsMiAmigoInvisibleWeb.GroupLive.Show do
  @moduledoc """
  Vista del grupo para sus miembros (SPEC 4.3, 6, 7, 12):

    * Invitación pendiente del propio email (aceptar/rechazar, sin autoaceptar).
    * Lobby `invitando`: roster, invitar/reenviar/expulsar, bloqueos y sorteo
      (solo creador), salir (miembro), wishlist propia.
    * Post-sorteo `sorteado`: dos tarjetas de chat (regalas / te regalan),
      color propio y destino en ciega, wishlist, transferir corona,
      abandonar/expulsar con reparación, archivar.
    * `cancelado` y archivado: lectura amable.

  Toda la autorización vive en `QuienEsMiAmigoInvisible.Groups`: esta vista
  solo pinta los DTOs autorizados y recarga ante cualquier aviso PubSub,
  por lo que un miembro expulsado pierde el acceso en el siguiente evento.
  """

  use QuienEsMiAmigoInvisibleWeb, :live_view

  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisibleWeb.GroupComponents, as: GC
  alias QuienEsMiAmigoInvisibleWeb.InviteCard
  alias QuienEsMiAmigoInvisibleWeb.Locale
  import QuienEsMiAmigoInvisibleWeb.GroupComponents, only: [mode_badge: 1, status_badge: 1]
  import QuienEsMiAmigoInvisibleWeb.GroupLive.LobbyComponents, only: [lobby: 1]
  import QuienEsMiAmigoInvisibleWeb.GroupLive.PostdrawComponents, only: [postdraw: 1]

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div :if={@view} id="group-page" class="stack-lg" data-group-id={@view.group.id}>
        <%= if @view.me.status == "pendiente" do %>
          <.pending_invitation invitation={pending_card_data(@view)} />
        <% else %>
          <.group_header view={@view} />

          <%= cond do %>
            <% @view.group.status == "cancelado" -> %>
              <.cancelled_group view={@view} />
            <% @view.group.status == "invitando" -> %>
              <.lobby
                view={@view}
                confirm={@confirm}
                streams={@streams}
                exclusions_empty?={@exclusions_empty?}
                invite_form={@invite_form}
                invite_contacts={@invite_contacts}
                invite_link_url={@invite_link_url}
                invite_card={@invite_card}
                exclusion_form={@exclusion_form}
                wishlist_form={@wishlist_form}
              />
            <% true -> %>
              <.postdraw
                view={@view}
                confirm={@confirm}
                streams={@streams}
                transfer_form={@transfer_form}
                wishlist_form={@wishlist_form}
              />
          <% end %>
        <% end %>
      </div>
    </Layouts.app>
    """
  end

  # ------------------------------------------------------------------
  # Cabecera común
  # ------------------------------------------------------------------

  defp group_header(assigns) do
    ~H"""
    <header id="group-header" class="page-header page-header--split">
      <div class="page-header__copy">
        <.link navigate={~p"/dashboard"} class="back-link">
          <.icon name="hero-arrow-left" class="size-4" /> {gettext("Mis grupos")}
        </.link>
        <h1 class={["page-header__title", GC.fit_class(@view.group.name)]}>{@view.group.name}</h1>
        <div class="cluster gap-2">
          <.mode_badge mode={@view.group.mode} />
          <.status_badge status={@view.group.status} archived?={@view.group.archived?} />
        </div>
        <p :if={@view.group.welcome_message} class="welcome-quote">
          {@view.group.welcome_message}
        </p>
        <GC.group_meta group={@view.group} />
      </div>
      <div
        :if={@view.group.created_by_me? and @view.group.status != "cancelado"}
        class="page-header__actions"
      >
        <.link navigate={~p"/groups/#{@view.group.id}/edit"} id="edit-group-link" class="btn button">
          <.icon name="hero-pencil-square" class="size-4" /> {gettext("Editar")}
        </.link>
      </div>
    </header>
    """
  end

  # ------------------------------------------------------------------
  # Invitación pendiente (SPEC 4.2: sin autoaceptar)
  # ------------------------------------------------------------------

  defp pending_invitation(assigns) do
    ~H"""
    <GC.invitation_ticket
      id="invitation-card"
      invitation={@invitation}
      heading="h1"
      data-role="pending-invitation"
    >
      {gettext(
        "te han invitado a jugar. Echa un ojo a los detalles: si aceptas, entrarás al lobby con el resto hasta que quien coordina haga el sorteo. Nadie más que tú con este email puede aceptar esta invitación."
      )}
      <:actions>
        <button
          id="invitation-accept"
          phx-click="accept"
          class="btn btn-primary btn-ink btn-lg button button--primary"
        >
          <.icon name="hero-check" class="size-5" /> {gettext("Aceptar invitación")}
        </button>
        <button id="invitation-reject" phx-click="reject" class="btn btn-ghost button button--ghost">
          {gettext("Rechazar")}
        </button>
      </:actions>
    </GC.invitation_ticket>
    """
  end

  # Datos del billete de invitación a partir de la vista del grupo (el
  # invitado pendiente aún no ve el roster, así que sin quién invita).
  defp pending_card_data(view) do
    %{
      group_name: view.group.name,
      mode: view.group.mode,
      creator_name: nil,
      welcome_message: view.group.welcome_message,
      budget_enabled: view.group.budget_enabled,
      budget_amount: view.group.budget_amount,
      budget_currency: view.group.budget_currency,
      date_enabled: view.group.date_enabled,
      exchange_date: view.group.exchange_date,
      exchange_place: view.group.exchange_place
    }
  end

  # ------------------------------------------------------------------
  # Grupo cancelado
  # ------------------------------------------------------------------

  defp cancelled_group(assigns) do
    ~H"""
    <section class="alert alert-info" id="cancelled-banner">
      <.icon name="hero-archive-box-x-mark" class="size-5" />
      <div>
        <p class="m-0 font-semibold">{gettext("Este grupo se ha cancelado")}</p>
        <p class="m-0 text-sm">
          {gettext(
            "Las invitaciones pendientes han caducado y no se puede sortear. Ya no hay nada que hacer aquí."
          )}
        </p>
      </div>
    </section>
    """
  end

  # ------------------------------------------------------------------
  # Mount / params
  # ------------------------------------------------------------------

  @impl true
  def mount(params, _session, socket) do
    if connected?(socket) do
      # Suscripción de solo-aviso: ante cualquier evento recargamos con
      # nuestros permisos; un expulsado pierde el acceso aquí mismo.
      Groups.subscribe(socket.assigns.current_scope, params["id"])
    end

    {:ok,
     assign(socket,
       page_title: gettext("Grupo"),
       view: nil,
       confirm: nil,
       invite_form: to_form(%{}, as: :invite),
       exclusion_form: to_form(%{}, as: :exclusion),
       transfer_form: to_form(%{}, as: :transfer),
       wishlist_form: to_form(%{}, as: :wishlist)
     )}
  end

  @impl true
  def handle_params(%{"id" => id}, _uri, socket) do
    socket = assign(socket, :group_id, id)

    case Groups.get_group_view(socket.assigns.current_scope, id) do
      {:ok, view} ->
        {:noreply, socket |> assign_view(view) |> reset_ui(view)}

      {:error, _reason} ->
        not_found(socket)
    end
  end

  # Datos del grupo. No toca formularios ni el diálogo abierto: una recarga
  # por lo que haga otra persona no debe borrar lo que estás escribiendo.
  defp assign_view(socket, view) do
    socket
    |> maybe_celebrate(socket.assigns[:view], view)
    |> assign(:page_title, view.group.name)
    |> assign(:view, view)
    |> assign(:invite_contacts, invite_contacts(socket, view))
    |> assign(:invite_link_url, invite_link_url(socket, view))
    |> assign(:invite_card, invite_card(socket, view))
    |> stream(
      :roster,
      Enum.map(view.roster, &Map.put(&1, :id, &1.membership_id)),
      reset: true
    )
    |> stream(:exclusions, view.exclusions || [], reset: true)
    |> assign(:exclusions_empty?, view.exclusions == [])
  end

  # Sugerencias al invitar: solo para quien puede invitar mientras se invita.
  defp invite_contacts(socket, %{group: %{status: "invitando", can_invite?: true} = group}),
    do: Groups.list_invite_contacts(socket.assigns.current_scope, group.id)

  defp invite_contacts(_socket, _view), do: []

  # URL del enlace de invitación en el dominio del idioma de quien lo ve.
  defp invite_link_url(socket, %{group: %{invite_token: token}}) when is_binary(token),
    do: Locale.url_for(socket.assigns[:locale] || Locale.default_locale(), ~p"/join/#{token}")

  defp invite_link_url(_socket, _view), do: nil

  # Textos de la imagen de vista previa del enlace (se dibuja en el
  # navegador), su clave y el texto para compartir.
  defp invite_card(socket, %{group: %{invite_token: token} = group, roster: roster})
       when is_binary(token) do
    locale = socket.assigns[:locale] || Locale.default_locale()
    organizer = Enum.find_value(roster, &(&1[:is_creator?] && &1[:name]))
    texts = InviteCard.texts(group, organizer, locale)

    %{texts: texts, key: InviteCard.key(texts), share_text: InviteCard.share_text(group, locale)}
  end

  defp invite_card(_socket, _view), do: nil

  # Tras abrir la página o completar una acción propia: formularios limpios
  # y diálogo cerrado.
  defp reset_ui(socket, view) do
    assign(socket,
      confirm: nil,
      invite_form: to_form(%{"resend" => "false"}, as: :invite),
      exclusion_form: to_form(%{}, as: :exclusion),
      transfer_form: to_form(%{}, as: :transfer),
      wishlist_form: to_form(%{"wishlist" => view.me.wishlist || ""}, as: :wishlist)
    )
  end

  # Papelillos para quien esté mirando el grupo justo cuando se sortea.
  defp maybe_celebrate(socket, %{group: %{status: "invitando"}}, %{group: %{status: "sorteado"}}),
    do: push_event(socket, "celebrate", %{})

  defp maybe_celebrate(socket, _previous, _view), do: socket

  defp not_found(socket) do
    # Amable y sin filtrar la existencia del grupo (SPEC 12/13).
    {:noreply,
     socket
     |> put_flash(:error, gettext("Ese grupo no existe o no te pertenece."))
     |> push_navigate(to: ~p"/dashboard")}
  end

  # ------------------------------------------------------------------
  # Eventos de invitación pendiente
  # ------------------------------------------------------------------

  @impl true
  def handle_event("accept", _params, socket) do
    membership_id = socket.assigns.view.me.membership_id

    case Groups.respond_invitation(socket.assigns.current_scope, membership_id, :accept) do
      {:ok, _dto} ->
        socket =
          socket
          |> put_flash(:info, gettext("¡Bienvenido! Ya estás dentro del grupo."))

        {:noreply, reload_group(socket)}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, GC.error_label(reason))}
    end
  end

  def handle_event("reject", _params, socket) do
    membership_id = socket.assigns.view.me.membership_id

    case Groups.respond_invitation(socket.assigns.current_scope, membership_id, :reject) do
      {:ok, _dto} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Has rechazado la invitación."))
         |> push_navigate(to: ~p"/dashboard")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, GC.error_label(reason))}
    end
  end

  # ------------------------------------------------------------------
  # Invitar / expulsar
  # ------------------------------------------------------------------

  def handle_event("invite", %{"invite" => %{"emails" => blob, "resend" => resend}}, socket) do
    emails = Groups.parse_emails(blob || "")
    opts = if resend == "true", do: [resend: true], else: []

    case emails do
      [] ->
        {:noreply, put_flash(socket, :error, gettext("Escribe al menos un email."))}

      _ ->
        case Groups.invite(
               socket.assigns.current_scope,
               socket.assigns.view.group.id,
               emails,
               opts
             ) do
          {:ok, %{invited: invited, reinvited: reinvited, skipped: skipped}} ->
            total = length(invited) + length(reinvited) + length(skipped)

            {:noreply,
             socket
             |> put_flash(
               :info,
               gettext("Hecho: %{count} invitación(es) en regla.", count: total)
             )
             |> push_event("invite:sent", %{})
             |> reload_group()}

          {:error, %{} = map} ->
            {:noreply, put_flash(socket, :error, invite_error(map))}

          {:error, reason} ->
            {:noreply, put_flash(socket, :error, GC.error_label(reason))}
        end
    end
  end

  def handle_event("toggle-invite-rights", %{"membership-id" => membership_id}, socket) do
    # OJO: Enum.find_value no vale aquí (false = can_invite? apagado es
    # falsy y lo trataría como "no encontrado").
    case Enum.find(socket.assigns.view.roster, &(&1.membership_id == membership_id)) do
      nil ->
        {:noreply, put_flash(socket, :error, GC.error_label(:not_found))}

      member ->
        granted? = Map.get(member, :can_invite?, false)

        case Groups.set_can_invite(
               socket.assigns.current_scope,
               socket.assigns.view.group.id,
               membership_id,
               not granted?
             ) do
          {:ok, _dto} ->
            msg =
              if granted?,
                do: gettext("Ya no puede invitar a este grupo."),
                else: gettext("Ya puede invitar a este grupo (solo invitar).")

            {:noreply, socket |> put_flash(:info, msg) |> reload_group()}

          {:error, reason} ->
            {:noreply, put_flash(socket, :error, GC.error_label(reason))}
        end
    end
  end

  def handle_event("expel", %{"membership-id" => membership_id}, socket) do
    {:noreply, open_confirm(socket, :expel, membership_id)}
  end

  def handle_event("expel-confirm", %{"membership-id" => membership_id}, socket) do
    opts = confirm_two_left_opts(socket)

    socket.assigns.current_scope
    |> Groups.remove_member(socket.assigns.view.group.id, membership_id, opts)
    |> done(socket, gettext("Hecho."), from: :confirm)
  end

  def handle_event("invite-link:create", _params, socket) do
    socket.assigns.current_scope
    |> Groups.invite_link(socket.assigns.view.group.id)
    |> done(socket, gettext("Enlace listo: compártelo con quien quieras."))
  end

  # Imagen de vista previa dibujada en el navegador (hook InviteImage). Solo
  # se acepta si corresponde a lo que hay que enseñar ahora (misma clave).
  def handle_event("invite-link:image", %{"png" => png, "key" => key}, socket) do
    with %{key: ^key} <- socket.assigns.invite_card,
         {:ok, png} <- Base.decode64(png),
         {:ok, _key} <-
           Groups.put_invite_image(
             socket.assigns.current_scope,
             socket.assigns.view.group.id,
             png,
             key
           ) do
      {:reply, %{ok: true}, update(socket, :view, &put_in(&1.group.invite_image_key, key))}
    else
      _ -> {:reply, %{ok: false}, socket}
    end
  end

  def handle_event("invite-link:reset", _params, socket) do
    socket.assigns.current_scope
    |> Groups.reset_invite_link(socket.assigns.view.group.id)
    |> done(socket, gettext("Enlace nuevo creado. El anterior ya no funciona."))
  end

  # ------------------------------------------------------------------
  # Bloqueos
  # ------------------------------------------------------------------

  def handle_event("add-exclusion", %{"exclusion" => params}, socket) do
    socket.assigns.current_scope
    |> Groups.add_exclusion(socket.assigns.view.group.id, params)
    |> done(socket, gettext("Bloqueo creado."))
  end

  def handle_event("delete-exclusion", %{"exclusion-id" => exclusion_id}, socket) do
    socket.assigns.current_scope
    |> Groups.delete_exclusion(socket.assigns.view.group.id, exclusion_id)
    |> done(socket, gettext("Bloqueo quitado."))
  end

  # ------------------------------------------------------------------
  # Sorteo / cancelar / archivar
  # ------------------------------------------------------------------

  def handle_event("draw", _params, socket) do
    {:noreply, open_confirm(socket, :draw)}
  end

  def handle_event("draw-confirm", _params, socket) do
    socket.assigns.current_scope
    |> Groups.draw_group(socket.assigns.view.group.id)
    |> done(socket, gettext("¡Sorteo hecho! Cada uno ya ve lo suyo."), from: :confirm)
  end

  def handle_event("cancel-group", _params, socket) do
    {:noreply, open_confirm(socket, :cancel_group)}
  end

  def handle_event("cancel-group-confirm", _params, socket) do
    socket.assigns.current_scope
    |> Groups.cancel_group(socket.assigns.view.group.id)
    |> done(socket, gettext("Grupo cancelado."), from: :confirm)
  end

  def handle_event("archive", _params, socket) do
    {:noreply, open_confirm(socket, :archive)}
  end

  def handle_event("archive-confirm", _params, socket) do
    socket.assigns.current_scope
    |> Groups.archive_group(socket.assigns.view.group.id)
    |> done(socket, gettext("Grupo archivado."), from: :confirm)
  end

  # ------------------------------------------------------------------
  # Salir / transferir
  # ------------------------------------------------------------------

  def handle_event("leave", _params, socket) do
    {:noreply, open_confirm(socket, :leave)}
  end

  def handle_event("leave-confirm", _params, socket) do
    opts = confirm_two_left_opts(socket)

    case Groups.leave_group(socket.assigns.current_scope, socket.assigns.view.group.id, opts) do
      {:ok, _dto} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Has salido del grupo."))
         |> push_navigate(to: ~p"/dashboard")}

      {:error, :confirm_two_left} ->
        {:noreply, ask_two_left(socket)}

      {:error, reason} ->
        {:noreply, confirm_error(socket, reason)}
    end
  end

  def handle_event("transfer", %{"transfer" => %{"to_membership_id" => to_id}}, socket) do
    if to_id in [nil, ""] do
      {:noreply, put_flash(socket, :error, gettext("Elige a quién transferir la coordinación."))}
    else
      {:noreply, open_confirm(socket, :transfer, to_id)}
    end
  end

  def handle_event("transfer-confirm", %{"membership-id" => to_id}, socket) do
    socket.assigns.current_scope
    |> Groups.transfer_creator(socket.assigns.view.group.id, to_id)
    |> done(socket, gettext("Corona transferida."), from: :confirm)
  end

  # ------------------------------------------------------------------
  # Wishlist y confirmaciones UI
  # ------------------------------------------------------------------

  def handle_event("save-wishlist", %{"wishlist" => %{"wishlist" => text}}, socket) do
    case Groups.update_wishlist(socket.assigns.current_scope, socket.assigns.view.group.id, %{
           "wishlist" => text
         }) do
      {:ok, _dto} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Wishlist guardada."))
         |> reload_group()}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply,
         socket
         |> assign(:wishlist_form, to_form(changeset, as: :wishlist))
         |> put_flash(:error, gettext("Revisa la wishlist: es demasiado larga."))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, GC.error_label(reason))}
    end
  end

  def handle_event("toggle-two-left", _params, socket) do
    # El checkbox es controlado por el servidor: cada click alterna.
    confirm = socket.assigns.confirm
    {:noreply, assign(socket, :confirm, %{confirm | two_left: not confirm.two_left})}
  end

  def handle_event("dismiss-confirm", _params, socket) do
    {:noreply, assign(socket, :confirm, nil)}
  end

  # ------------------------------------------------------------------
  # PubSub: recargar con permisos ante cualquier aviso
  # ------------------------------------------------------------------

  @impl true
  def handle_info({:groups, :message_created, _group_id, _meta}, socket) do
    {:noreply, socket}
  end

  # Cualquier otro aviso (también forjados o desconocidos): recarga
  # autorizada o salida amable, nunca crash.
  def handle_info({:groups, _event, _group_id, _meta}, socket) do
    {:noreply, reload_group(socket, reset_ui: false)}
  end

  def handle_info(_other, socket) do
    {:noreply, socket}
  end

  # ------------------------------------------------------------------
  # Helpers
  # ------------------------------------------------------------------

  defp open_confirm(socket, action, target_id \\ nil) do
    assign(socket, :confirm, %{
      action: action,
      target_id: target_id,
      needs_two_left: false,
      two_left: false
    })
  end

  # Resultado de una acción propia: flash y recarga (formularios limpios,
  # diálogo cerrado) o el error. `from: :confirm` si venía del diálogo:
  # el error lo cierra, y :confirm_two_left pide el segundo paso.
  defp done(result, socket, ok_message, opts \\ []) do
    from_confirm? = opts[:from] == :confirm

    case result do
      {:ok, _value} ->
        {:noreply, socket |> put_flash(:info, ok_message) |> reload_group()}

      {:error, :confirm_two_left} when from_confirm? ->
        {:noreply, ask_two_left(socket)}

      {:error, reason} when from_confirm? ->
        {:noreply, confirm_error(socket, reason)}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, GC.error_label(reason))}
    end
  end

  defp reload_group(socket, opts \\ []) do
    case Groups.get_group_view(socket.assigns.current_scope, socket.assigns.group_id) do
      {:ok, view} ->
        socket = assign_view(socket, view)
        if Keyword.get(opts, :reset_ui, true), do: reset_ui(socket, view), else: socket

      {:error, _reason} ->
        # Ya no somos miembros (expulsión, salida en otra pestaña…).
        socket
        |> put_flash(:info, gettext("Ya no perteneces a ese grupo."))
        |> push_navigate(to: ~p"/dashboard")
    end
  end

  defp confirm_two_left_opts(socket) do
    confirm = socket.assigns.confirm

    if confirm && confirm.two_left do
      [confirm_two_left: true]
    else
      []
    end
  end

  defp ask_two_left(socket) do
    confirm = socket.assigns.confirm

    socket
    |> assign(:confirm, %{confirm | needs_two_left: true, two_left: false})
    |> put_flash(:error, GC.error_label(:confirm_two_left))
  end

  defp confirm_error(socket, reason) do
    socket
    |> assign(:confirm, nil)
    |> put_flash(:error, GC.error_label(reason))
  end

  defp invite_error(%{invalid_emails: emails}) when is_list(emails) and emails != [] do
    gettext("Estos emails no parecen válidos: ") <> Enum.join(emails, ", ")
  end

  defp invite_error(%{already_members: emails}) when is_list(emails) and emails != [] do
    gettext("Ya son miembros de este grupo: ") <> Enum.join(emails, ", ")
  end

  defp invite_error(_map), do: gettext("No se han podido enviar las invitaciones.")
end
