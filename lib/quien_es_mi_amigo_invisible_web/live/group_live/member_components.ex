defmodule QuienEsMiAmigoInvisibleWeb.GroupLive.MemberComponents do
  @moduledoc """
  Tarjetas comunes a las dos fases del grupo: miembros (roster, con sus
  acciones de creador) y wishlist propia.

  Componentes de `QuienEsMiAmigoInvisibleWeb.GroupLive.Show`: reciben los
  DTOs autorizados de la vista y sus formularios; los eventos los atiende
  la propia LiveView.
  """

  use QuienEsMiAmigoInvisibleWeb, :html

  @doc "Miembros del grupo (y, para quien coordina, sus acciones)."
  attr :view, :map, required: true
  attr :confirm, :map, default: nil
  attr :streams, :any, required: true

  def roster_card(assigns) do
    ~H"""
    <section class="surface" id="roster-card">
      <div class="cluster justify-between mb-2">
        <h2 class="section-heading">{gettext("Participantes")}</h2>
        <span class="badge tabular" id="members-count">
          {Enum.count(@view.roster, &(&1.status == "aceptada"))} {gettext("aceptados")}
        </span>
      </div>

      <ul class="list" id="roster" phx-update="stream">
        <li :for={{dom_id, member} <- @streams.roster} id={dom_id} class="list-row roster-row">
          <div class="list-col-grow flex items-center gap-3">
            <%= if member.status == "aceptada" do %>
              <span
                class={["avatar-dot", member.is_creator? && "avatar-dot--creator"]}
                aria-hidden="true"
              >
                {String.first(member.name || "?")}
              </span>
              <span class="stack gap-0.5 min-w-0">
                <span class="roster-name">{member.name}</span>
                <span
                  :if={member.is_creator? or member.can_invite?}
                  class="cluster gap-1.5 text-xs"
                >
                  <span :if={member.is_creator?} class="cluster gap-1 font-semibold text-warn">
                    <.icon name="hero-star-solid" class="size-3" /> {gettext("Coordina")}
                  </span>
                  <span
                    :if={member.can_invite?}
                    class="badge badge-sm bg-forest-soft text-forest-deep"
                  >
                    {gettext("Puede invitar")}
                  </span>
                </span>
              </span>
            <% else %>
              <span class="avatar-dot avatar-dot--pending" aria-hidden="true">
                <.icon name="hero-envelope" class="size-4" />
              </span>
              <span class="stack gap-1 min-w-0 items-start">
                <span class="font-semibold text-ink-soft truncate max-w-full">{member.email}</span>
                <span class="badge badge-sm bg-warn-soft text-warn">{gettext("Pendiente de responder")}</span>
              </span>
            <% end %>
          </div>

          <div
            :if={
              @view.group.can_invite? and @view.group.status in ["invitando", "sorteado"] and
                not @view.group.archived?
            }
            class="cluster"
          >
            <button
              :if={@view.group.status == "invitando" and member.status == "pendiente"}
              id={"expel-#{member.membership_id}"}
              phx-click="expel"
              phx-value-membership-id={member.membership_id}
              class="btn btn-ghost btn-sm btn-quiet-danger button button--ghost"
            >
              {gettext("Quitar")}
            </button>
            <button
              :if={
                @view.group.created_by_me? and member.status == "aceptada" and
                  not member.is_creator?
              }
              id={"expel-#{member.membership_id}"}
              phx-click="expel"
              phx-value-membership-id={member.membership_id}
              class="btn btn-ghost btn-sm btn-quiet-danger button button--ghost"
            >
              <%= if @view.group.status == "sorteado" do %>
                {gettext("Marcar abandono")}
              <% else %>
                {gettext("Expulsar")}
              <% end %>
            </button>
            <button
              :if={
                @view.group.created_by_me? and @view.group.status == "invitando" and
                  member.status == "aceptada" and not member.is_creator?
              }
              id={"invite-rights-#{member.membership_id}"}
              phx-click="toggle-invite-rights"
              phx-value-membership-id={member.membership_id}
              class="btn btn-ghost btn-sm button button--ghost"
              title={
                if member.can_invite?,
                  do: gettext("Quitarle el permiso para invitar"),
                  else: gettext("Darle permiso para invitar (sin expulsar ni sortear)")
              }
            >
              <.icon
                name={if member.can_invite?, do: "hero-check", else: "hero-envelope"}
                class="size-4"
              />
              {if member.can_invite?,
                do: gettext("Quitar invitación"),
                else: gettext("Dar invitación")}
            </button>
          </div>
        </li>
      </ul>

      <p :if={not @view.group.created_by_me?} class="mt-3 mb-0 text-xs text-ink-soft">
        {gettext("Los emails pendientes se muestran enmascarados para proteger su privacidad.")}
      </p>

      <div
        :if={
          @view.group.status == "invitando" and @view.me.can_leave? and not @view.group.created_by_me?
        }
        class="mt-4 pt-4 border-t border-paper-edge"
      >
        <button
          id="leave-button"
          phx-click="leave"
          class="btn btn-ghost btn-sm btn-quiet-danger button button--ghost"
        >
          <.icon name="hero-arrow-right-start-on-rectangle" class="size-4" /> {gettext(
            "Salir del grupo"
          )}
        </button>
      </div>
    </section>
    """
  end

  @doc "Wishlist propia (si el grupo la tiene activada)."
  attr :view, :map, required: true
  attr :form, Phoenix.HTML.Form, required: true

  def wishlist_card(assigns) do
    ~H"""
    <section :if={@view.group.wishlist_enabled} class="surface stack" id="wishlist-card">
      <div>
        <h2 class="section-heading mb-1">{gettext("Tu wishlist")}</h2>
        <p class="m-0 text-sm leading-relaxed text-ink-soft">
          {gettext("Tallas, gustos, ideas, enlaces… Solo lo verá quien te regala.")}
          <%= if not @view.me.wishlist_editable? do %>
            <span class="font-semibold">{gettext("Ya está cerrada (pasó la fecha de entrega).")}</span>
          <% end %>
        </p>
      </div>

      <.form for={@form} id="wishlist-form" phx-submit="save-wishlist" class="form-grid">
        <.input
          field={@form[:wishlist]}
          type="textarea"
          label={gettext("Tus ideas de regalo")}
          rows="5"
          placeholder={gettext("Talla M, me encanta el café de especialidad, nada de calcetines…")}
          maxlength="5000"
        />
        <div :if={@view.me.wishlist_editable?}>
          <button
            type="submit"
            class="btn btn-primary button button--primary"
            phx-disable-with={gettext("Guardando...")}
          >
            {gettext("Guardar wishlist")}
          </button>
        </div>
      </.form>
    </section>
    """
  end
end
