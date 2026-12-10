defmodule QuienEsMiAmigoInvisibleWeb.QuickDrawLive.Show do
  @moduledoc """
  Página pública de un sorteo rápido (`/s/:slug`): datos, participantes,
  ideas de regalo y el botón «Ver mi amigo invisible» (eliges tu nombre,
  confirmas en una hoja inferior y se descubre una sola vez).

  El navegador guarda en `localStorage` (hook `.QuickDrawKeys`) dos
  claves por sorteo, que el servidor solo conoce como hash:

    * `me`: la de quien ya descubrió su nombre. Al volver se manda y se
      enseña otra vez su resultado (tapado). También va en su enlace
      privado (`/s/<slug>#me=…`), por si cambia de navegador.
    * `org`: la del organizador (llega en `#org=…` al crear el sorteo).
      Activa el panel para compartir, liberar nombres y borrar.

  Los fragmentos `#me=`/`#org=` no se envían al servidor: el hook los lee,
  los guarda y los quita de la barra de direcciones.
  """

  use QuienEsMiAmigoInvisibleWeb, :live_view

  alias QuienEsMiAmigoInvisible.QuickDraws
  alias QuienEsMiAmigoInvisible.QuickDraws.Participant
  alias QuienEsMiAmigoInvisibleWeb.{GiftArt, GiftIdeas, GiftShop}
  alias QuienEsMiAmigoInvisibleWeb.QuickDrawCard
  alias QuienEsMiAmigoInvisibleWeb.GroupComponents, as: GC
  alias QuienEsMiAmigoInvisibleWeb.Locale

  @impl true
  def render(%{draw: nil} = assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <GC.empty_state
        id="quick-draw-missing"
        icon="hero-gift"
        title={gettext("Este sorteo no existe")}
      >
        <p class="m-0">
          {gettext("Puede que el enlace esté mal copiado o que el sorteo ya se haya borrado.")}
        </p>
        <.link navigate={quick_new_path(@locale)} class="btn btn-primary" id="quick-missing-new">
          {gettext("Hacer un sorteo rápido")}
        </.link>
      </GC.empty_state>
    </Layouts.app>
    """
  end

  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="quick" id="quick-draw" phx-hook=".QuickDrawKeys" data-slug={@draw.slug}>
        <%!-- Organizador: lo primero es compartir; lo demás, plegado. --%>
        <section :if={@admin_key} class="quick-admin" id="quick-admin">
          <div class="quick-admin__head">
            <span class="quick-admin__badge">
              <.icon name="hero-key" class="size-4" /> {gettext("Organizas tú")}
            </span>
            <h2 class="quick-admin__title">{gettext("Manda el enlace al grupo")}</h2>
            <p class="quick-admin__lede">
              {gettext("Tú tampoco ves las parejas: cada persona descubre solo la suya.")}
            </p>
          </div>

          <%!-- El menú de compartir del móvil (ahí ya están WhatsApp, copiar…).
               Donde no existe (algunos escritorios), copia el enlace. --%>
          <div
            id="quick-share"
            class="quick-share"
            phx-hook="ShareLink"
            data-url={@url}
            data-title={gettext("Amigo invisible «%{name}»", name: @draw.name)}
            data-text={QuickDrawCard.share_text(@draw, @locale)}
            data-copied={gettext("¡Copiado!")}
          >
            <button
              type="button"
              id="quick-share-primary"
              class="btn btn-lg quick-share__primary"
              data-share-primary
            >
              <.icon name="hero-share" class="size-5" />
              <span data-share-copy-label>{gettext("Compartir enlace")}</span>
            </button>
            <p class="quick-share__url" id="quick-share-url">
              <.icon name="hero-link-mini" class="size-4" />
              <span>{String.replace(@url, ~r{^https?://}, "")}</span>
            </p>
          </div>

          <%!-- Dibuja y sube la imagen de vista previa si falta o ha cambiado. --%>
          <div
            id="quick-share-image"
            phx-hook="InviteImage"
            data-texts={JSON.encode!(@card.texts)}
            data-key={@card.key}
            data-stored-key={@draw.share_image_key}
            hidden
          >
          </div>

          <button
            type="button"
            class="quick-admin__toggle"
            id="quick-manage-toggle"
            phx-click="toggle_manage"
            aria-expanded={to_string(@manage_open)}
            aria-controls="quick-manage"
          >
            <span>
              <.icon name="hero-adjustments-horizontal" class="size-4" />
              {gettext("Gestionar sorteo")}
            </span>
            <span class="quick-admin__toggle-meta">
              {gettext("%{claimed} de %{total} vistos",
                claimed: claimed_count(@draw),
                total: length(@draw.participants)
              )}
              <.icon
                name="hero-chevron-down"
                class={["size-4 quick-admin__chevron", @manage_open && "is-open"]}
              />
            </span>
          </button>

          <div :if={@manage_open} class="quick-manage" id="quick-manage">
            <div class="quick-manage__block">
              <h3 class="quick-manage__title">{gettext("Quién lo ha visto")}</h3>
              <ul class="quick-admin__list" id="quick-admin-list">
                <li :for={p <- @draw.participants} class="quick-admin__row">
                  <span class="quick-admin__name">{p.name}</span>
                  <%= if p.claimed? do %>
                    <span class="quick-status is-seen">
                      <.icon name="hero-check-mini" class="size-4" /> {gettext("Visto")}
                    </span>
                    <button
                      type="button"
                      id={"quick-release-#{p.id}"}
                      class="btn btn-ghost btn-sm"
                      phx-click="release"
                      phx-value-id={p.id}
                      data-confirm={
                        gettext(
                          "Liberar a %{name}: su enlace deja de valer y el nombre se podrá descubrir otra vez. Úsalo si perdió el móvil o lo abrió otra persona. ¿Seguro?",
                          name: p.name
                        )
                      }
                    >
                      <.icon name="hero-arrow-path" class="size-4" /> {gettext("Liberar")}
                    </button>
                  <% else %>
                    <span class="quick-status">{gettext("Pendiente")}</span>
                  <% end %>
                </li>
              </ul>
              <p class="quick-manage__hint">
                {gettext(
                  "«Liberar» sirve si alguien perdió el móvil o abrió un nombre que no era el suyo."
                )}
              </p>
            </div>

            <div class="quick-manage__block">
              <h3 class="quick-manage__title">{gettext("Tu enlace de organizador")}</h3>
              <p class="quick-manage__hint">
                {gettext(
                  "Guárdalo para gestionar el sorteo desde otro móvil. No lo compartas: permite liberar nombres y borrar el sorteo."
                )}
              </p>
              <.share_box
                id="quick-org-link"
                url={@url <> "#org=" <> @admin_key}
                title={@draw.name}
                label={gettext("Tu enlace de organizador")}
                whatsapp={false}
              />
            </div>

            <div>
              <button
                type="button"
                id="quick-delete"
                class="btn btn-ghost btn-sm btn-quiet-danger"
                phx-click="delete"
                data-confirm={
                  gettext("Se borrará el sorteo para todos y el enlace dejará de funcionar. ¿Seguro?")
                }
              >
                <.icon name="hero-trash" class="size-4" /> {gettext("Borrar sorteo")}
              </button>
            </div>
          </div>
        </section>

        <%!-- El boleto: qué es, cuánto, cuándo y el botón. --%>
        <article class="ticket quick-ticket" id="quick-draw-header">
          <p class="quick-ticket__kicker">
            <.icon name="hero-gift" class="size-4" /> {gettext("Amigo invisible · Sorteo hecho")}
          </p>
          <h1 class={["ticket__title quick-ticket__title", GC.fit_class(@draw.name, 28)]}>
            {@draw.name}
          </h1>

          <dl class="quick-stats">
            <div class="quick-stats__item" id="quick-draw-budget">
              <dt>{gettext("Presupuesto")}</dt>
              <dd>
                <%= if @draw.budget_amount do %>
                  {format_amount(@draw.budget_amount)} {@draw.budget_currency}
                <% else %>
                  <span class="quick-stats__empty">{gettext("Libre")}</span>
                <% end %>
              </dd>
            </div>
            <div class="quick-stats__item" id="quick-draw-date">
              <dt>{gettext("Entrega")}</dt>
              <dd>
                <%= if @draw.exchange_date do %>
                  {GC.format_date(@draw.exchange_date)}
                <% else %>
                  <span class="quick-stats__empty">{gettext("Por decidir")}</span>
                <% end %>
              </dd>
            </div>
            <div class="quick-stats__item">
              <dt>{gettext("Personas")}</dt>
              <dd>{length(@draw.participants)}</dd>
            </div>
            <div :if={@draw.exchange_place} class="quick-stats__item quick-stats__item--wide">
              <dt>{gettext("Lugar")}</dt>
              <dd>{@draw.exchange_place}</dd>
            </div>
          </dl>

          <div :if={@draw.notes} class="quick-ticket__notes" id="quick-draw-notes">
            <p class="quick-ticket__label">{gettext("Normas")}</p>
            <p class="m-0"><span>{@draw.notes}</span></p>
          </div>

          <%!-- Talón: el botón para descubrir o, ya descubierto, el resultado
               (tapado al volver). --%>
          <div
            class={["quick-ticket__stub", @me && "quick-ticket__stub--reveal"]}
            id="quick-stage"
            aria-live="polite"
          >
            <%= if @me do %>
              <div
                id="quick-reveal"
                class={[
                  "reveal-card reveal-card--giving quick-reveal",
                  @stage == :mine && "is-covered"
                ]}
              >
                <div class="quick-reveal__head">
                  <h2 class="reveal-card__heading">
                    {gettext("%{name}, te toca regalar a…", name: @me.me.name)}
                  </h2>
                  <button
                    type="button"
                    class="cover-toggle"
                    id="quick-cover"
                    phx-click={JS.toggle_class("is-covered", to: "#quick-reveal")}
                    aria-controls="quick-reveal"
                  >
                    <.icon name="hero-eye-slash" class="size-4" />
                    <span class="cover-toggle__hide">{gettext("Tapar")}</span>
                    <span class="cover-toggle__show">{gettext("Destapar")}</span>
                  </button>
                </div>
                <p class={["reveal-name", GC.fit_class(@me.receiver, 16)]} id="quick-receiver">
                  {@me.receiver}
                </p>
                <div class="quick-wish" id="quick-receiver-wish">
                  <p class="quick-wish__label">
                    <.icon name="hero-gift" class="size-4" /> {gettext("Lo que le haría ilusión")}
                  </p>
                  <%= if @me.receiver_wishlist do %>
                    <p class="quick-wish__text" id="quick-receiver-wishlist">
                      {@me.receiver_wishlist}
                    </p>
                  <% else %>
                    <p class="quick-wish__empty" id="quick-receiver-wishlist-empty">
                      {gettext("Todavía no ha escrito nada. Si lo hace, lo verás aquí.")}
                    </p>
                  <% end %>
                </div>
              </div>
            <% else %>
              <div
                id="quick-invite"
                class="quick-ticket__actions"
                phx-hook="ShareLink"
                data-url={@url}
                data-title={gettext("Amigo invisible «%{name}»", name: @draw.name)}
                data-text={QuickDrawCard.share_text(@draw, @locale)}
                data-copied={gettext("¡Copiado!")}
              >
                <button
                  type="button"
                  id="quick-start"
                  class="btn btn-lg quick-ticket__cta"
                  phx-click="start"
                >
                  <.icon name="hero-gift" class="size-5" /> {gettext("Ver mi amigo invisible")}
                </button>
                <%!-- Cualquiera puede pasar el enlace, no solo quien organiza. --%>
                <button
                  type="button"
                  id="quick-invite-share"
                  class="btn btn-lg quick-ticket__share"
                  data-share-primary
                >
                  <.icon name="hero-share" class="size-5" />
                  <span data-share-copy-label>{gettext("Compartir")}</span>
                </button>
              </div>
              <p class="quick-ticket__hint">
                {gettext("Elige tu nombre. Cada nombre se descubre una sola vez.")}
              </p>
            <% end %>
          </div>
        </article>

        <%!-- Tu lista de deseos (la lee quien te regala). --%>
        <section :if={@me} class="quick-result" id="quick-result">
          <section class="quick-mywish" id="quick-wishlist">
            <div>
              <h3 class="quick-keep__title">
                <.icon name="hero-pencil-square" class="size-4" /> {gettext("Tu lista de deseos")}
              </h3>
              <p class="m-0 text-sm text-ink-soft">
                {gettext(
                  "Tallas, gustos, ideas, enlaces… Solo lo leerá quien te regala, y tú seguirás sin saber quién es."
                )}
              </p>
            </div>
            <.form
              for={@wish_form}
              id="quick-wishlist-form"
              phx-change="wishlist_change"
              phx-submit="save_wishlist"
              class="quick-mywish__form"
            >
              <.input
                field={@wish_form[:wishlist]}
                type="textarea"
                rows="4"
                maxlength={Participant.max_wishlist_length()}
                aria-label={gettext("Tu lista de deseos")}
                placeholder={gettext("Talla M, me encanta el café, nada de calcetines…")}
              />
              <div class="quick-mywish__foot">
                <span class="quick-mywish__status" id="quick-wishlist-status">
                  <%= cond do %>
                    <% @wish_dirty -> %>
                      {gettext("Sin guardar")}
                    <% @me.me.wishlist -> %>
                      <.icon name="hero-check-mini" class="size-4" /> {gettext("Guardada")}
                    <% true -> %>
                      {nil}
                  <% end %>
                </span>
                <button
                  type="submit"
                  id="quick-wishlist-save"
                  class="btn btn-primary btn-sm"
                  phx-disable-with={gettext("Guardando...")}
                >
                  {gettext("Guardar lista")}
                </button>
              </div>
            </.form>
          </section>
        </section>

        <%!-- Quién juega e ideas. --%>
        <%!-- Ideas: búsquedas de Amazon ya filtradas por el presupuesto. --%>
        <section class="quick-panel quick-shop" id="quick-ideas">
          <header class="quick-panel__head">
            <h2 class="quick-panel__title">
              <.icon name="hero-light-bulb" class="size-5" /> {gettext("¿Sin ideas para regalar?")}
            </h2>
            <span :if={@draw.budget_amount} class="quick-panel__meta">
              {budget_label(@draw)}
            </span>
          </header>

          <%= if @shop != [] do %>
            <div class="quick-shop__cards">
              <a
                :for={cat <- Enum.take(@shop, 2)}
                href={cat.url}
                target="_blank"
                rel="sponsored noopener"
                class={["quick-shop__card", "is-#{cat.id}"]}
                id={"quick-shop-#{cat.id}"}
              >
                <span class="quick-shop__art">
                  <GiftArt.art name={cat.id} />
                </span>
                <span class="quick-shop__body">
                  <span class="quick-shop__title">{cat.label}</span>
                  <span :if={@draw.budget_amount} class="quick-shop__price">
                    {budget_label(@draw)}
                  </span>
                  <span class="quick-shop__cta">
                    {gettext("Ver ideas en Amazon")}
                    <.icon name="hero-arrow-up-right-mini" class="size-4" />
                  </span>
                </span>
              </a>
            </div>
            <div class="quick-shop__more">
              <span class="quick-shop__more-label">{gettext("Más ideas:")}</span>
              <a
                :for={cat <- Enum.drop(@shop, 2)}
                href={cat.url}
                target="_blank"
                rel="sponsored noopener"
                class="quick-shop__chip"
                id={"quick-shop-#{cat.id}"}
              >
                <span aria-hidden="true">{cat.emoji}</span> {cat.label}
              </a>
            </div>
          <% else %>
            <ul class="quick-ideas">
              <li :for={idea <- GiftIdeas.for_budget(@draw.budget_amount, @draw.budget_currency)}>
                {idea}
              </li>
            </ul>
          <% end %>
        </section>

        <section class="quick-panel" id="quick-people">
          <header class="quick-panel__head">
            <h2 class="quick-panel__title">
              <.icon name="hero-user-group" class="size-5" /> {gettext("Quién juega")}
            </h2>
            <span class="quick-panel__meta" id="quick-claimed-count">
              {gettext("%{claimed} de %{total} ya lo han visto",
                claimed: claimed_count(@draw),
                total: length(@draw.participants)
              )}
            </span>
          </header>
          <div
            class="quick-meter"
            role="progressbar"
            aria-valuemin="0"
            aria-valuemax={length(@draw.participants)}
            aria-valuenow={claimed_count(@draw)}
            aria-labelledby="quick-claimed-count"
          >
            <span style={"width: #{progress(@draw)}%"}></span>
          </div>
          <ul class="quick-people">
            <li
              :for={p <- @draw.participants}
              id={"quick-person-#{p.id}"}
              class={["quick-people__name", p.claimed? && "is-claimed"]}
            >
              <.icon :if={p.claimed?} name="hero-check-circle-solid" class="size-4" />
              <span>{p.name}</span>
            </li>
          </ul>
        </section>

        <%!-- Al final: el enlace privado, por si cambia de móvil. --%>
        <div :if={@me} class="quick-keep" id="quick-keep">
          <div>
            <h3 class="quick-keep__title">
              <.icon name="hero-bookmark" class="size-4" /> {gettext("Guárdalo por si acaso")}
            </h3>
            <p class="m-0 text-sm text-ink-soft">
              {gettext(
                "Con tu enlace privado lo vuelves a ver desde cualquier móvil o navegador. Es solo para ti: no lo compartas."
              )}
            </p>
          </div>
          <.share_box
            id="quick-me-link"
            url={@url <> "#me=" <> @me.secret}
            title={@draw.name}
            label={gettext("Tu enlace privado")}
            whatsapp={false}
          />
          <button
            type="button"
            id="quick-forget"
            class="quick-keep__forget"
            phx-click="forget"
            data-confirm={
              gettext(
                "Este navegador dejará de recordarlo. Solo podrás volver a verlo con tu enlace privado. ¿Seguro?"
              )
            }
          >
            {gettext("¿No eres %{name}? Olvidar en este navegador", name: @me.me.name)}
          </button>
        </div>

        <aside class="quick-upsell" id="quick-upsell">
          <p class="m-0">
            <strong>{gettext("¿El año que viene, con chat anónimo?")}</strong>
            {gettext(
              "Con un grupo podéis pedir pistas sin desvelar quién es, apuntar wishlists, bloquear parejas o jugar a ciegas por colores."
            )}
          </p>
          <.link href={~p"/"} class="btn btn-sm" id="quick-upsell-link">
            {gettext("Ver cómo funciona")}
          </.link>
        </aside>

        <%!-- Hoja «¿Quién eres?»: eliges y confirmas abajo. --%>
        <div
          :if={@picking}
          id="quick-sheet"
          class="modal-overlay quick-sheet"
          phx-window-keydown="close"
          phx-key="escape"
        >
          <div class="modal-backdrop" phx-click="close" aria-hidden="true"></div>
          <section
            class="modal-dialog surface quick-sheet__dialog"
            role="dialog"
            aria-modal="true"
            aria-labelledby="quick-sheet-title"
          >
            <header class="quick-sheet__head">
              <h2 id="quick-sheet-title" class="modal-title m-0">{gettext("¿Quién eres?")}</h2>
              <button
                type="button"
                class="quick-sheet__close"
                id="quick-sheet-close"
                phx-click="close"
                aria-label={gettext("Cerrar")}
              >
                <.icon name="hero-x-mark" class="size-5" />
              </button>
            </header>
            <p class="quick-sheet__hint">
              {gettext("Toca tu nombre. Mira solo el tuyo: el resto se daría cuenta.")}
            </p>

            <ul class="quick-pick" id="quick-pick">
              <li :for={p <- @draw.participants}>
                <button
                  type="button"
                  id={"quick-pick-#{p.id}"}
                  class={[
                    "quick-pick__name",
                    p.claimed? && "is-claimed",
                    @picked && @picked.id == p.id && "is-picked"
                  ]}
                  phx-click="pick"
                  phx-value-id={p.id}
                  disabled={p.claimed?}
                  aria-pressed={to_string(!!(@picked && @picked.id == p.id))}
                >
                  <span>{p.name}</span>
                  <small :if={p.claimed?}>{gettext("ya descubierto")}</small>
                </button>
              </li>
            </ul>

            <footer class="quick-sheet__foot">
              <%= if @picked do %>
                <div class="quick-sheet__confirm" id="quick-confirm">
                  <p class="quick-sheet__warn">
                    {gettext("Solo se descubre una vez y este navegador lo recordará.")}
                  </p>
                  <button
                    type="button"
                    id="quick-confirm-yes"
                    class="btn btn-primary btn-lg quick-sheet__go"
                    phx-click="confirm"
                    phx-disable-with={gettext("Destapando…")}
                  >
                    <.icon name="hero-sparkles" class="size-5" />
                    {gettext("Soy %{name}: destapar", name: @picked.name)}
                  </button>
                </div>
              <% else %>
                <p class="quick-sheet__warn">
                  {gettext(
                    "¿Tu nombre sale como descubierto y no has sido tú? Pide a quien organiza que lo libere."
                  )}
                </p>
                <button type="button" class="btn btn-lg quick-sheet__go" disabled>
                  {gettext("Elige tu nombre")}
                </button>
              <% end %>
            </footer>
          </section>
        </div>
      </div>

      <script :type={Phoenix.LiveView.ColocatedHook} name=".QuickDrawKeys">
        // Claves del sorteo en este navegador: {me, org}. El fragmento
        // (#me=… / #org=…) manda sobre lo guardado y se borra de la URL.
        export default {
          mounted() {
            this.handleEvent("quick:store", ({kind, value}) => this.store(kind, value))
            this.handleEvent("quick:forget", ({kind}) => this.store(kind, null))
            this.sync()
          },
          reconnected() { this.sync() },
          storageKey() { return "quick-draw:" + this.el.dataset.slug },
          read() {
            try { return JSON.parse(localStorage.getItem(this.storageKey()) || "{}") || {} }
            catch(_e) { return {} }
          },
          store(kind, value) {
            const data = this.read()
            if(value){ data[kind] = value } else { delete data[kind] }
            try { localStorage.setItem(this.storageKey(), JSON.stringify(data)) } catch(_e) {}
          },
          sync() {
            // También sin claves: así sale en «Tus sorteos» de /sorteo-rapido.
            this.store("seen", Date.now())
            const hash = new URLSearchParams(window.location.hash.slice(1))
            let fromHash = false
            for(const kind of ["me", "org"]){
              const value = hash.get(kind)
              if(value){ this.store(kind, value); fromHash = true }
            }
            if(fromHash){
              history.replaceState(history.state, "", window.location.pathname + window.location.search)
            }
            const {me, org} = this.read()
            if(me || org){ this.pushEvent("keys", {me: me || null, org: org || null}) }
          }
        }
      </script>
    </Layouts.app>
    """
  end

  attr :id, :string, required: true
  attr :url, :string, required: true
  attr :title, :string, required: true
  attr :text, :string, default: nil
  attr :label, :string, required: true
  attr :whatsapp, :boolean, default: true

  defp share_box(assigns) do
    ~H"""
    <div
      id={@id}
      class="invite-link__share"
      phx-hook="ShareLink"
      data-url={@url}
      data-title={@title}
      data-text={@text}
      data-copied={gettext("¡Copiado!")}
    >
      <input
        id={"#{@id}-url"}
        type="text"
        class="input invite-link__url"
        value={@url}
        readonly
        aria-label={@label}
        data-share-url
      />
      <div class="invite-link__actions">
        <button type="button" id={"#{@id}-copy"} class="btn btn-sm" data-share-copy>
          <.icon name="hero-clipboard-document" class="size-4" />
          <span data-share-copy-label>{gettext("Copiar")}</span>
        </button>
        <a
          :if={@whatsapp}
          id={"#{@id}-whatsapp"}
          class="btn btn-sm invite-link__whatsapp"
          href={"https://wa.me/?" <> URI.encode_query(%{"text" => whatsapp_text(@text, @url)})}
          target="_blank"
          rel="noopener"
        >
          <.icon name="hero-chat-bubble-oval-left-ellipsis" class="size-4" /> WhatsApp
        </a>
        <button
          :if={@whatsapp}
          type="button"
          id={"#{@id}-native"}
          class="btn btn-sm"
          data-share-native
          hidden
        >
          <.icon name="hero-share" class="size-4" /> {gettext("Compartir")}
        </button>
      </div>
    </div>
    """
  end

  @impl true
  def mount(%{"slug" => slug}, _session, socket) do
    case QuickDraws.get_public(slug) do
      nil ->
        {:ok, assign(socket, draw: nil, page_title: gettext("Este sorteo no existe"))}

      draw ->
        if connected?(socket), do: QuickDraws.subscribe(draw.id)
        locale = socket.assigns[:locale] || "es"
        url = Locale.url_for(locale, ~p"/s/#{draw.slug}")
        # En el idioma del sorteo: si el organizador lo abre en los dos
        # dominios, la imagen no cambia de idioma cada vez.
        texts = QuickDrawCard.texts(draw, draw.locale)

        {:ok,
         assign(socket,
           draw: draw,
           url: url,
           card: %{texts: texts, key: QuickDrawCard.key(texts)},
           shop: GiftShop.categories(draw.budget_amount, draw.budget_currency),
           stage: :idle,
           picking: false,
           picked: nil,
           manage_open: false,
           me: nil,
           wish_form: nil,
           wish_dirty: false,
           admin_key: nil,
           page_title: gettext("Amigo invisible «%{name}»", name: draw.name),
           share_title: gettext("Amigo invisible «%{name}»", name: draw.name),
           share_description: QuickDrawCard.description(draw, locale),
           share_url: url,
           share_image: share_image(draw, locale),
           share_image_alt: gettext("Amigo invisible «%{name}»", name: draw.name)
         )}
    end
  end

  @impl true
  # Sorteo borrado mientras estaba abierto: lo que llegue tarde no hace nada.
  def handle_event(_event, _params, %{assigns: %{draw: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("keys", params, socket) do
    {:noreply, socket |> restore_me(params["me"]) |> restore_admin(params["org"])}
  end

  # Imagen de vista previa dibujada en el navegador del organizador (hook
  # InviteImage). Solo si corresponde a lo que hay que enseñar ahora.
  def handle_event("invite-link:image", %{"png" => png, "key" => key}, socket) do
    with %{key: ^key} <- socket.assigns.card,
         {:ok, png} <- Base.decode64(png),
         :ok <-
           QuickDraws.put_share_image(
             socket.assigns.draw.slug,
             socket.assigns.admin_key,
             png,
             key
           ) do
      {:reply, %{ok: true}, update(socket, :draw, &Map.put(&1, :share_image_key, key))}
    else
      _ -> {:reply, %{ok: false}, socket}
    end
  end

  def handle_event("start", _params, socket) do
    if socket.assigns.me,
      do: {:noreply, socket},
      else: {:noreply, socket |> assign(picking: true, picked: nil) |> refresh()}
  end

  def handle_event("close", _params, socket) do
    {:noreply, assign(socket, picking: false, picked: nil)}
  end

  def handle_event("toggle_manage", _params, socket) do
    {:noreply, update(socket, :manage_open, &(not &1))}
  end

  def handle_event("pick", %{"id" => id}, socket) do
    case Enum.find(socket.assigns.draw.participants, &(&1.id == id and not &1.claimed?)) do
      nil -> {:noreply, socket |> assign(picked: nil) |> refresh()}
      picked -> {:noreply, assign(socket, picked: picked)}
    end
  end

  def handle_event("confirm", _params, %{assigns: %{picked: nil}} = socket),
    do: {:noreply, socket}

  def handle_event("confirm", _params, socket) do
    case QuickDraws.claim(socket.assigns.draw.slug, socket.assigns.picked.id) do
      {:ok, %{secret: secret} = reveal} ->
        {:noreply,
         socket
         |> assign_me(reveal)
         |> assign(stage: :revealed, picking: false, picked: nil)
         |> push_event("quick:store", %{kind: "me", value: secret})
         |> push_event("celebrate", %{})
         |> refresh()}

      {:error, :already_claimed} ->
        {:noreply,
         socket
         |> put_flash(
           :error,
           gettext(
             "Ese nombre ya se ha descubierto. Si es el tuyo, pide a quien organiza que lo libere."
           )
         )
         |> assign(picked: nil)
         |> refresh()}

      {:error, :not_found} ->
        {:noreply, socket |> assign(picked: nil) |> refresh()}
    end
  end

  def handle_event("wishlist_change", %{"wishlist" => params}, socket) do
    form =
      socket.assigns.me.me.wishlist
      |> QuickDraws.change_wishlist()
      |> Ecto.Changeset.cast(params, [:wishlist])
      |> to_form(as: :wishlist)

    {:noreply, assign(socket, wish_form: form, wish_dirty: true)}
  end

  def handle_event("save_wishlist", %{"wishlist" => params}, %{assigns: %{me: %{}}} = socket) do
    case QuickDraws.update_wishlist(socket.assigns.draw.slug, socket.assigns.me.secret, params) do
      {:ok, wishlist} ->
        me = put_in(socket.assigns.me, [:me, :wishlist], wishlist)
        {:noreply, assign_me(socket, me)}

      {:error, :invalid} ->
        {:noreply, socket |> forget_me() |> refresh()}

      {:error, changeset} ->
        {:noreply,
         assign(socket, wish_form: to_form(changeset, as: :wishlist, action: :validate))}
    end
  end

  def handle_event("save_wishlist", _params, socket), do: {:noreply, socket}

  def handle_event("forget", _params, socket) do
    {:noreply, forget_me(socket)}
  end

  def handle_event("release", %{"id" => id}, socket) do
    case QuickDraws.release(socket.assigns.draw.slug, socket.assigns.admin_key, id) do
      :ok ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Nombre liberado: ya se puede volver a descubrir."))
         |> refresh()}

      {:error, _reason} ->
        {:noreply, refresh(socket)}
    end
  end

  def handle_event("delete", _params, socket) do
    case QuickDraws.delete_draw(socket.assigns.draw.slug, socket.assigns.admin_key) do
      :ok ->
        {:noreply,
         socket
         |> assign(:deleted_by_me, true)
         |> push_event("quick:forget", %{kind: "org"})
         |> put_flash(:info, gettext("Sorteo borrado."))
         |> push_navigate(to: quick_new_path(socket.assigns.locale))}

      {:error, _reason} ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_info({:quick_draw, _event}, %{assigns: %{draw: nil}} = socket),
    do: {:noreply, socket}

  def handle_info({:quick_draw, :changed}, socket), do: {:noreply, refresh(socket)}

  # Quien lo borra ya se va con «Sorteo borrado.»: sin el aviso de error.
  def handle_info({:quick_draw, :deleted}, %{assigns: %{deleted_by_me: true}} = socket),
    do: {:noreply, socket}

  def handle_info({:quick_draw, :deleted}, socket) do
    {:noreply,
     socket
     |> put_flash(:error, gettext("Quien lo organizaba ha borrado este sorteo."))
     |> assign(draw: nil, page_title: gettext("Este sorteo no existe"))}
  end

  defp restore_me(socket, secret) when is_binary(secret) and secret != "" do
    case QuickDraws.restore(socket.assigns.draw.slug, secret) do
      {:ok, reveal} ->
        socket
        |> assign_me(Map.put(reveal, :secret, secret))
        |> assign(stage: :mine, picking: false, picked: nil)

      {:error, :invalid} ->
        push_event(socket, "quick:forget", %{kind: "me"})
    end
  end

  defp restore_me(socket, _secret), do: socket

  defp assign_me(socket, me) do
    form = me.me.wishlist |> QuickDraws.change_wishlist() |> to_form(as: :wishlist)
    assign(socket, me: me, wish_form: form, wish_dirty: false)
  end

  defp forget_me(socket) do
    socket
    |> assign(me: nil, wish_form: nil, wish_dirty: false, stage: :idle)
    |> push_event("quick:forget", %{kind: "me"})
  end

  defp restore_admin(socket, key) when is_binary(key) and key != "" do
    if QuickDraws.admin?(socket.assigns.draw.slug, key) do
      assign(socket, admin_key: key)
    else
      push_event(socket, "quick:forget", %{kind: "org"})
    end
  end

  defp restore_admin(socket, _key), do: socket

  # Vuelve a leer nombres y estados. Si el organizador ha liberado el
  # nombre de quien mira, su clave ya no vale: se olvida.
  defp refresh(socket) do
    case QuickDraws.get_public(socket.assigns.draw.slug) do
      nil ->
        assign(socket, draw: nil)

      draw ->
        picked =
          with %{id: id} <- socket.assigns[:picked],
               %{claimed?: false} = p <- Enum.find(draw.participants, &(&1.id == id)) do
            p
          else
            _ -> nil
          end

        socket = assign(socket, draw: draw, picked: picked)

        case socket.assigns.me do
          %{me: %{id: my_id}, secret: secret} = me ->
            # La lista de a quién regalo puede haber cambiado; y si me han
            # liberado el nombre, la clave ya no vale.
            case QuickDraws.restore(draw.slug, secret) do
              {:ok, %{me: %{id: ^my_id}, receiver_wishlist: wishlist}} ->
                assign(socket, me: %{me | receiver_wishlist: wishlist})

              _ ->
                forget_me(socket)
            end

          _ ->
            socket
        end
    end
  end

  # La imagen propia del sorteo (con la clave para que las redes no
  # enseñen una versión vieja); si no, la genérica de la web.
  defp share_image(%{share_image_key: key, slug: slug}, locale) when is_binary(key),
    do: Locale.url_for(locale, ~p"/s/#{slug}/image.png?v=#{key}")

  defp share_image(_draw, _locale), do: nil

  defp budget_label(draw) do
    gettext("hasta %{amount} %{currency}",
      amount: format_amount(draw.budget_amount),
      currency: draw.budget_currency
    )
  end

  defp claimed_count(draw), do: Enum.count(draw.participants, & &1.claimed?)

  defp progress(%{participants: []}), do: 0
  defp progress(draw), do: round(claimed_count(draw) * 100 / length(draw.participants))

  defp format_amount(%Decimal{} = amount),
    do: amount |> Decimal.normalize() |> Decimal.to_string(:normal)

  defp whatsapp_text(nil, url), do: url
  defp whatsapp_text(text, url), do: text <> "\n" <> url

  defp quick_new_path("en"), do: ~p"/quick-draw"
  defp quick_new_path(_locale), do: ~p"/sorteo-rapido"
end
