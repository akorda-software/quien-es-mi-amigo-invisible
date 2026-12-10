defmodule QuienEsMiAmigoInvisibleWeb.GroupLive.LobbyComponents do
  @moduledoc """
  Fase `invitando` de la vista del grupo: sorteo (o espera), miembros,
  invitaciones, bloqueos y wishlist.

  Componentes de `QuienEsMiAmigoInvisibleWeb.GroupLive.Show`: reciben los
  DTOs autorizados de la vista y sus formularios; los eventos los atiende
  la propia LiveView.
  """

  use QuienEsMiAmigoInvisibleWeb, :html

  alias QuienEsMiAmigoInvisibleWeb.GroupComponents, as: GC
  import QuienEsMiAmigoInvisibleWeb.GroupLive.MemberComponents
  import QuienEsMiAmigoInvisibleWeb.GroupLive.ConfirmDialog

  @doc "Vista del grupo mientras se invita (antes del sorteo)."
  attr :view, :map, required: true
  attr :confirm, :map, default: nil
  attr :streams, :any, required: true
  attr :exclusions_empty?, :boolean, required: true
  attr :invite_form, Phoenix.HTML.Form, required: true
  attr :invite_contacts, :list, default: [], doc: "sugerencias (emails que ya invitaste)"
  attr :invite_link_url, :string, default: nil, doc: "URL del enlace de invitación, si existe"
  attr :invite_card, :map, default: nil, doc: "textos y clave de la imagen del enlace"
  attr :exclusion_form, Phoenix.HTML.Form, required: true
  attr :wishlist_form, Phoenix.HTML.Form, required: true

  def lobby(assigns) do
    ~H"""
    <div class="stack-lg">
      <.draw_card :if={@view.group.created_by_me?} view={@view} confirm={@confirm} />
      <.waiting_card :if={not @view.group.created_by_me?} view={@view} />

      <div class="group-grid">
        <div class="people">
          <.roster_card view={@view} confirm={@confirm} streams={@streams} />
          <.invite_card
            :if={@view.group.can_invite?}
            view={@view}
            form={@invite_form}
            contacts={@invite_contacts}
            link_url={@invite_link_url}
            card={@invite_card}
          />
        </div>

        <div class="stack-lg">
          <.exclusions_card
            :if={@view.group.created_by_me?}
            view={@view}
            streams={@streams}
            form={@exclusion_form}
            exclusions_empty?={@exclusions_empty?}
          />
          <.wishlist_card view={@view} form={@wishlist_form} />
        </div>
      </div>

      <.confirm_panel :if={@confirm} confirm={@confirm} view={@view} />
    </div>
    """
  end

  defp draw_card(assigns) do
    readiness = assigns.view.draw_readiness
    accepted = (readiness && readiness.accepted_count) || 0
    pending = (readiness && readiness.pending_count) || 0
    ready? = !!(readiness && readiness.can_draw)

    assigns =
      assign(assigns,
        ready?: ready?,
        accepted: accepted,
        pending: pending,
        headline: draw_headline(readiness, accepted, pending)
      )

    ~H"""
    <section class={["draw-status", @ready? && "draw-status--ready"]} id="draw-panel">
      <div class="draw-status__main">
        <h2 class="draw-status__title">{@headline}</h2>
        <div :if={@view.draw_readiness} class="draw-meter" aria-hidden="true">
          <span
            :for={i <- 0..(max(@accepted, 3) + @pending - 1)//1}
            class={[
              "draw-meter__slot",
              i < @accepted && "draw-meter__slot--accepted",
              i >= max(@accepted, 3) && "draw-meter__slot--pending"
            ]}
            style={"--i: #{i}"}
          />
        </div>
        <p :if={@view.draw_readiness} class="draw-status__counts tabular">
          {@accepted} {gettext("aceptados")} · {@pending} {gettext("pendientes")} · {gettext(
            "mínimo 3"
          )}
        </p>

        <%= if @ready? do %>
          <p class="draw-status__note">
            {gettext("Cuando sortees, cada persona verá")}
            <%= if @view.group.mode == "ciega" do %>
              {gettext("sus dos colores secretos.")}
            <% else %>
              {gettext("a quién regala.")}
            <% end %>
            {gettext("No se puede repetir.")}
          </p>
        <% else %>
          <div class="draw-status__reason" id="draw-readiness-reason" role="status">
            <.icon name="hero-information-circle" class="size-5 shrink-0" />
            <div class="stack gap-1">
              <p class="m-0 text-sm font-semibold">
                {GC.draw_reason_label(@view.draw_readiness && @view.draw_readiness.reason)}
              </p>
              <p
                :if={@view.draw_readiness && @view.draw_readiness.reason == :draw_infeasible}
                class="m-0 text-xs"
              >
                {gettext(
                  "Prueba a quitar algún bloqueo: los marcados abajo podrían desbloquear el sorteo."
                )}
              </p>
            </div>
          </div>
        <% end %>
      </div>

      <div class="draw-status__side">
        <%= if @ready? do %>
          <button
            id="draw-button"
            phx-click="draw"
            class="btn btn-primary btn-ink btn-lg button button--primary"
          >
            <.icon name="hero-sparkles" class="size-5" /> {gettext("Sortear")}
          </button>
        <% else %>
          <button id="draw-button" disabled class="btn btn-primary btn-lg button button--primary">
            <.icon name="hero-sparkles" class="size-5" /> {gettext("Sortear")}
          </button>
        <% end %>
        <button
          :if={not @view.group.archived?}
          id="cancel-group-button"
          phx-click="cancel-group"
          class="btn btn-ghost btn-sm btn-quiet-danger button button--ghost"
        >
          <.icon name="hero-x-circle" class="size-4" /> {gettext("Cancelar grupo")}
        </button>
      </div>
    </section>
    """
  end

  # Titular de la franja de estado: qué falta, en cristiano.

  # Titular de la franja de estado: qué falta, en cristiano.
  defp draw_headline(%{can_draw: true}, _accepted, _pending),
    do: gettext("Todo listo para sortear")

  defp draw_headline(%{reason: :min_members}, accepted, _pending) do
    case 3 - accepted do
      1 -> gettext("Falta 1 persona")
      n -> gettext("Faltan %{count} personas", count: n)
    end
  end

  defp draw_headline(%{reason: :pending_invites}, _accepted, 1),
    do: gettext("Esperando 1 respuesta")

  defp draw_headline(%{reason: :pending_invites}, _accepted, pending),
    do: gettext("Esperando %{count} respuestas", count: pending)

  defp draw_headline(%{reason: :draw_infeasible}, _accepted, _pending),
    do: gettext("Los bloqueos no cuadran")

  defp draw_headline(_readiness, _accepted, _pending), do: gettext("Sorteo")

  defp waiting_card(assigns) do
    ~H"""
    <section class="draw-status draw-status--waiting" id="waiting-card">
      <div class="draw-status__main">
        <h2 class="draw-status__title cluster gap-3">
          <span class="pulse-dot" aria-hidden="true"></span> {gettext("Esperando al sorteo")}
        </h2>
        <p class="draw-status__note">
          {gettext("Cuando quien coordina el grupo sortee, aquí aparecerán tus chats anónimos.")}
        </p>
      </div>
    </section>
    """
  end

  defp invite_card(assigns) do
    ~H"""
    <section class="surface stack" id="invite-card">
      <div>
        <h2 class="section-heading mb-1">{gettext("Invitar por email")}</h2>
        <p class="m-0 text-sm text-ink-soft">
          {gettext(
            "Escribe cada email y pulsa Enter (o coma). También puedes pegar una lista entera."
          )}
        </p>
        <p :if={not @view.group.created_by_me?} class="m-0 text-sm text-ink-soft">
          {gettext(
            "Tienes permiso para invitar. Expulsar, sortear y bloqueos lo lleva quien coordina."
          )}
        </p>
      </div>

      <.form for={@form} id="invite-form" phx-submit="invite" class="form-grid">
        <.email_chips id="invite-emails" name={@form[:emails].name} contacts={@contacts} />
        <.input
          type="checkbox"
          field={@form[:resend]}
          label={gettext("Reenviar el email a quien ya esté pendiente")}
        />
        <div>
          <button
            type="submit"
            class="btn btn-primary button button--primary"
            phx-disable-with={gettext("Enviando...")}
          >
            <.icon name="hero-envelope" class="size-4" /> {gettext("Enviar invitaciones")}
          </button>
        </div>
      </.form>

      <.invite_link view={@view} url={@link_url} card={@card} />
    </section>
    """
  end

  defp exclusions_card(assigns) do
    ~H"""
    <section class="surface stack" id="exclusions-card">
      <div>
        <h2 class="section-heading mb-1">{gettext("Bloqueos")}</h2>
        <p class="m-0 text-sm leading-relaxed text-ink-soft">
          {gettext(
            "“X no regala a Y” es direccional: para que una pareja no se regale entre sí, crea los dos sentidos (Ana → Bruno y Bruno → Ana). Nadie más ve esta lista."
          )}
        </p>
      </div>

      <.form
        for={@form}
        id="exclusion-form"
        phx-submit="add-exclusion"
        class="form-grid sm:grid-cols-[1fr_1fr_auto] gap-3 items-end"
      >
        <.input
          field={@form[:giver_membership_id]}
          type="select"
          label={gettext("Quien no regala")}
          options={member_options(@view)}
          prompt={gettext("Elige")}
        />
        <.input
          field={@form[:receiver_membership_id]}
          type="select"
          label={gettext("A quién")}
          options={member_options(@view)}
          prompt={gettext("Elige")}
        />
        <button type="submit" class="btn button" phx-disable-with="...">
          <.icon name="hero-no-symbol" class="size-4" /> {gettext("Bloquear")}
        </button>
      </.form>

      <ul class="list" id="exclusions" phx-update="stream">
        <li
          :for={{dom_id, exclusion} <- @streams.exclusions}
          id={dom_id}
          class="list-row items-center"
        >
          <div class="list-col-grow text-sm">
            <span class="font-semibold">{exclusion.giver_name}</span>
            <span class="text-ink-soft">{gettext("no regala a")}</span>
            <span class="font-semibold">{exclusion.receiver_name}</span>
          </div>
          <button
            id={"delete-exclusion-#{exclusion.id}"}
            phx-click="delete-exclusion"
            phx-value-exclusion-id={exclusion.id}
            class="btn btn-ghost button button--ghost text-sm"
            aria-label={gettext("Quitar bloqueo de %{name}", name: exclusion.giver_name)}
          >
            <.icon name="hero-trash" class="size-4" />
          </button>
        </li>
      </ul>
      <p
        :if={@exclusions_empty?}
        class="m-0 text-sm text-ink-soft"
        id="exclusions-empty"
      >
        {gettext("Sin bloqueos por ahora.")}
      </p>
    </section>
    """
  end

  defp member_options(view) do
    view.roster
    |> Enum.filter(&(&1.status == "aceptada"))
    |> Enum.map(&{&1.name || gettext("Miembro"), &1.membership_id})
  end

  # Campo de emails con chips (hook EmailChips, que gestiona su DOM: por eso
  # phx-update="ignore"). Envía `name` como un email por línea, igual que el
  # antiguo textarea, así que el servidor no cambia.
  attr :id, :string, required: true
  attr :name, :string, required: true
  attr :contacts, :list, default: []

  defp email_chips(assigns) do
    ~H"""
    <div
      id={@id}
      class="chips"
      phx-hook="EmailChips"
      phx-update="ignore"
      data-contacts={JSON.encode!(@contacts)}
      data-placeholder={gettext("nombre@ejemplo.com")}
      data-invalid={gettext("Eso no parece un email. Corrígelo antes de añadirlo.")}
      data-remove-label={gettext("Quitar")}
    >
      <label for={"#{@id}-input"} class="label mb-1">{gettext("Emails para invitar")}</label>
      <div class="chips__box">
        <div class="chips__field" data-chips-field>
          <ul class="chips__list" data-chips-list aria-label={gettext("Emails añadidos")}></ul>
          <input
            id={"#{@id}-input"}
            type="text"
            inputmode="email"
            autocomplete="off"
            autocapitalize="off"
            spellcheck="false"
            enterkeyhint="done"
            class="chips__input"
            placeholder={gettext("nombre@ejemplo.com")}
            role="combobox"
            aria-autocomplete="list"
            aria-expanded="false"
            aria-controls={"#{@id}-menu"}
            aria-describedby={"#{@id}-hint"}
            data-chips-input
          />
        </div>
        <ul id={"#{@id}-menu"} class="chips__menu" role="listbox" data-chips-menu hidden></ul>
      </div>
      <p id={"#{@id}-hint"} class="chips__hint" aria-live="polite" data-chips-hint>
        {gettext("Pulsa Enter o coma tras cada email.")}
      </p>
      <input type="hidden" name={@name} value="" data-chips-value />
    </div>
    """
  end

  # Invitar con un enlace: crearlo, copiarlo, mandarlo por WhatsApp o con
  # el menú de compartir del móvil (hook ShareLink). Quien creó el grupo
  # puede cambiarlo (el anterior deja de valer).
  attr :view, :map, required: true
  attr :url, :string, default: nil
  attr :card, :map, default: nil, doc: "%{texts, key, share_text} de InviteCard"

  defp invite_link(assigns) do
    ~H"""
    <div id="invite-link" class="invite-link">
      <div>
        <h3 class="invite-link__title">{gettext("O invita con un enlace")}</h3>
        <p class="m-0 text-sm text-ink-soft">
          {gettext(
            "Compártelo por WhatsApp o donde quieras: quien lo abra se apunta con su cuenta. Si entra alguien que no toca, puedes expulsarle."
          )}
        </p>
      </div>

      <%= if @url do %>
        <div
          id="invite-link-share"
          class="invite-link__share"
          phx-hook="ShareLink"
          data-url={@url}
          data-title={gettext("Amigo invisible «%{group}»", group: @view.group.name)}
          data-text={@card && @card.share_text}
          data-copied={gettext("¡Copiado!")}
        >
          <input
            id="invite-link-url"
            type="text"
            class="input invite-link__url"
            value={@url}
            readonly
            aria-label={gettext("Enlace de invitación")}
            data-share-url
          />
          <div class="invite-link__actions">
            <button type="button" id="invite-link-copy" class="btn btn-sm" data-share-copy>
              <.icon name="hero-clipboard-document" class="size-4" />
              <span data-share-copy-label>{gettext("Copiar")}</span>
            </button>
            <a
              id="invite-link-whatsapp"
              class="btn btn-sm invite-link__whatsapp"
              href={whatsapp_url(@card, @url)}
              target="_blank"
              rel="noopener"
            >
              <.icon name="hero-chat-bubble-oval-left-ellipsis" class="size-4" /> WhatsApp
            </a>
            <button
              type="button"
              id="invite-link-native"
              class="btn btn-sm"
              data-share-native
              hidden
            >
              <.icon name="hero-share" class="size-4" /> {gettext("Compartir")}
            </button>
            <button
              :if={@view.group.created_by_me?}
              type="button"
              id="invite-link-reset"
              class="btn btn-ghost btn-sm btn-quiet-danger"
              phx-click="invite-link:reset"
              data-confirm={gettext("El enlace actual dejará de funcionar. ¿Crear uno nuevo?")}
            >
              <.icon name="hero-arrow-path" class="size-4" /> {gettext("Cambiar enlace")}
            </button>
          </div>
          <%!-- Dibuja y sube la imagen de vista previa si falta o ha cambiado. --%>
          <div
            :if={@card}
            id="invite-link-image"
            phx-hook="InviteImage"
            data-texts={JSON.encode!(@card.texts)}
            data-key={@card.key}
            data-stored-key={@view.group.invite_image_key}
            hidden
          >
          </div>
        </div>
      <% else %>
        <div>
          <button
            type="button"
            id="invite-link-create"
            class="btn button"
            phx-click="invite-link:create"
            phx-disable-with={gettext("Creando…")}
          >
            <.icon name="hero-link" class="size-4" /> {gettext("Crear enlace de invitación")}
          </button>
        </div>
      <% end %>
    </div>
    """
  end

  defp whatsapp_url(card, url) do
    text = if card, do: card.share_text <> "\n" <> url, else: url
    "https://wa.me/?" <> URI.encode_query(%{"text" => text})
  end
end
