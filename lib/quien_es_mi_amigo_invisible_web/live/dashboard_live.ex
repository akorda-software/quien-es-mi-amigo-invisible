defmodule QuienEsMiAmigoInvisibleWeb.DashboardLive do
  @moduledoc """
  Dashboard del usuario (SPEC sección 12): invitaciones pendientes con
  aceptar/rechazar, "Mis grupos" con insignias, archivo y vacíos.
  """

  use QuienEsMiAmigoInvisibleWeb, :live_view

  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisibleWeb.GroupComponents, as: GC
  import QuienEsMiAmigoInvisibleWeb.GroupComponents, only: [mode_badge: 1, status_badge: 1]

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        {gettext("Mis grupos")}
        <:subtitle>
          {gettext("Tus partidas de Amigo Invisible y las invitaciones que te han enviado.")}
        </:subtitle>
        <:actions>
          <.button navigate={~p"/groups/new"} id="create-group" variant="primary">
            <.icon name="hero-plus" class="size-4" /> {gettext("Crear grupo")}
          </.button>
        </:actions>
      </.header>

      <div class="stack-lg">
        <section :if={not @invitations_empty?} id="invitations" aria-labelledby="invitations-title">
          <h2 id="invitations-title" class="section-heading mb-4">
            {gettext("Te han invitado")}
          </h2>
          <div class="stack" phx-update="stream" id="invitations-list">
            <GC.invitation_ticket
              :for={{dom_id, invitation} <- @streams.invitations}
              id={dom_id}
              invitation={invitation}
              data-group-id={invitation.group_id}
            >
              {gettext("te ha invitado a jugar.")}
              <:actions>
                <button
                  id={"accept-invitation-#{invitation.membership_id}"}
                  phx-click="accept"
                  phx-value-membership-id={invitation.membership_id}
                  class="btn btn-primary btn-ink button button--primary"
                >
                  <.icon name="hero-check" class="size-4" /> {gettext("Aceptar")}
                </button>
                <button
                  id={"reject-invitation-#{invitation.membership_id}"}
                  phx-click="reject"
                  phx-value-membership-id={invitation.membership_id}
                  class="btn btn-ghost button button--ghost"
                >
                  {gettext("Rechazar")}
                </button>
              </:actions>
            </GC.invitation_ticket>
          </div>
        </section>

        <section id="groups" aria-labelledby="groups-title">
          <div class="cluster justify-between mb-4">
            <h2 id="groups-title" class="section-heading m-0">
              {if(@show_archived, do: gettext("Todos los grupos"), else: gettext("Grupos activos"))}
            </h2>
            <.link
              patch={if @show_archived, do: ~p"/dashboard", else: ~p"/dashboard?archivados=1"}
              id="toggle-archived"
              class="btn btn-ghost btn-sm button button--ghost text-ink-soft"
            >
              <.icon
                name={if @show_archived, do: "hero-eye-slash", else: "hero-archive-box"}
                class="size-4"
              />
              {if @show_archived, do: gettext("Ocultar archivados"), else: gettext("Ver archivados")}
            </.link>
          </div>

          <div
            :if={@groups_empty?}
            id="groups-empty"
            class="surface"
            data-role="empty-state"
          >
            <GC.empty_state
              id="groups-empty-state"
              icon="hero-gift"
              title={gettext("Aún no hay sorteo")}
            >
              {gettext(
                "Todavía no estás en ningún grupo. Crea uno e invita a tu gente, o espera a que te llegue una invitación."
              )}
              <:actions>
                <.button navigate={~p"/groups/new"} id="empty-create-group" variant="primary">
                  <.icon name="hero-plus" class="size-4" /> {gettext("Crear grupo")}
                </.button>
              </:actions>
            </GC.empty_state>
          </div>

          <div :if={not @groups_empty?} class="stack gap-3" phx-update="stream" id="groups-list">
            <article
              :for={{dom_id, group} <- @streams.groups}
              id={dom_id}
              class="surface group-row"
              data-group-id={group.id}
            >
              <div class="stack gap-2 min-w-0 flex-1">
                <div class="cluster gap-2">
                  <h3 class="group-row__title">{group.name}</h3>
                  <span :if={group.role == :creator} class="badge bg-warn-soft text-warn">
                    <.icon name="hero-star-solid" class="size-3" /> {gettext("Coordinas tú")}
                  </span>
                </div>
                <div class="cluster gap-2">
                  <.mode_badge mode={group.mode} />
                  <.status_badge status={group.status} archived?={group.archived?} />
                  <span class="stat ml-1">
                    <.icon name="hero-users" class="size-4" /> {group.member_count}
                  </span>
                  <span :if={group.date_enabled} class="stat">
                    <.icon name="hero-calendar-days" class="size-4" />
                    {GC.format_date(group.exchange_date)}
                  </span>
                </div>
              </div>
              <.link
                navigate={~p"/groups/#{group.id}"}
                class="btn button shrink-0 group-row__link"
                aria-label={gettext("Abrir %{name}", name: group.name)}
              >
                <span class="group-row__link-label">{gettext("Abrir")}</span>
                <.icon name="hero-arrow-right" class="size-4" />
              </.link>
            </article>
          </div>
        </section>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: gettext("Mis grupos"),
       show_archived: false,
       groups: [],
       invitations: [],
       groups_empty?: true,
       invitations_empty?: true
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    show_archived = params["archivados"] == "1"

    {:ok, %{groups: groups, invitations: invitations}} =
      Groups.list_dashboard(socket.assigns.current_scope, include_archived: show_archived)

    {:noreply,
     socket
     |> assign(:show_archived, show_archived)
     |> assign(:groups, groups)
     |> assign(:invitations, invitations)
     |> assign(:groups_empty?, groups == [])
     |> assign(:invitations_empty?, invitations == [])
     |> stream(:groups, groups, reset: true)
     |> stream(
       :invitations,
       Enum.map(invitations, &Map.put(&1, :id, &1.membership_id)),
       reset: true
     )}
  end

  @impl true
  def handle_event("accept", %{"membership-id" => membership_id}, socket) do
    case Groups.respond_invitation(socket.assigns.current_scope, membership_id, :accept) do
      {:ok, _dto} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("¡Invitación aceptada! Ya estás dentro."))
         |> push_navigate(to: group_path(socket, membership_id))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, GC.error_label(reason))}
    end
  end

  def handle_event("reject", %{"membership-id" => membership_id}, socket) do
    case Groups.respond_invitation(socket.assigns.current_scope, membership_id, :reject) do
      {:ok, _dto} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Invitación rechazada."))
         |> push_navigate(to: ~p"/dashboard")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, GC.error_label(reason))}
    end
  end

  defp group_path(socket, membership_id) do
    invitation =
      Enum.find(socket.assigns.invitations, fn invitation ->
        invitation.membership_id == membership_id
      end)

    if invitation, do: ~p"/groups/#{invitation.group_id}", else: ~p"/dashboard"
  end
end
