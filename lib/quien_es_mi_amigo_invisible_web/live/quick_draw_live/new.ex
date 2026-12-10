defmodule QuienEsMiAmigoInvisibleWeb.QuickDrawLive.New do
  @moduledoc """
  Crear un sorteo rápido (`/sorteo-rapido`, `/quick-draw`): sin cuenta ni
  emails, en tres pasos de una sola pantalla cada uno:

    1. Quién juega: una casilla por persona (se pueden pegar varios
       nombres separados por comas en una casilla).
    2. Bloqueos (opcional): "A no regala a B", y con "ni al revés" para
       parejas. Avisa en vivo si con esos bloqueos no hay sorteo posible.
    3. Detalles: nombre, presupuesto, fecha, lugar y normas.

  Todo el formulario vive en `@params` (cada paso solo pinta sus campos y
  se fusiona al cambiar). Al terminar se sortea y se salta a la página
  pública con la clave del organizador en el fragmento (`#org=…`), que no
  llega al servidor ni a los logs.

  Límite de creación por conexión: `QuickDraws.create_draw/2` con la
  huella de la IP (`ClientIp`).
  """

  use QuienEsMiAmigoInvisibleWeb, :live_view

  alias QuienEsMiAmigoInvisible.QuickDraws
  alias QuienEsMiAmigoInvisible.QuickDraws.QuickDraw
  alias QuienEsMiAmigoInvisibleWeb.{ClientIp, Seo}
  alias QuienEsMiAmigoInvisibleWeb.CoreComponents
  alias QuienEsMiAmigoInvisibleWeb.GroupComponents, as: GC

  @min_rows 3

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="wizard" id="quick-new">
        <header class="wizard__head">
          <p class="wizard__kicker">
            <.icon name="hero-bolt" class="size-4" /> {gettext("Sin cuentas ni emails")}
          </p>
          <h1 class="wizard__heading">{gettext("Sorteo rápido")}</h1>
          <p class="wizard__lede">
            {gettext(
              "Escribe los nombres, se sortea al momento y compartes un enlace. Cada uno elige su nombre y descubre a quién regala."
            )}
          </p>
        </header>

        <%!-- Sorteos que este navegador ya ha abierto (localStorage). --%>
        <section
          id="quick-mine"
          class="quick-mine"
          phx-hook=".QuickDrawList"
          hidden={@my_draws_count == 0 or @step != 1}
          aria-labelledby="quick-mine-title"
        >
          <h2 class="quick-mine__title" id="quick-mine-title">
            <.icon name="hero-device-phone-mobile" class="size-4" />
            {gettext("Tus sorteos en este dispositivo")}
          </h2>
          <ul class="quick-mine__list" id="quick-mine-list" phx-update="stream">
            <li :for={{id, item} <- @streams.my_draws} id={id}>
              <.link navigate={~p"/s/#{item.slug}"} class="quick-mine__item">
                <span class="quick-mine__icon" aria-hidden="true">
                  <.icon name="hero-gift" class="size-5" />
                </span>
                <span class="quick-mine__body">
                  <span class="quick-mine__name">{item.name}</span>
                  <span class="quick-mine__meta">
                    <span :if={item.exchange_date}>{GC.format_date(item.exchange_date)} ·</span>
                    {gettext("%{claimed}/%{count} descubiertos",
                      claimed: item.claimed,
                      count: item.people
                    )}
                  </span>
                </span>
                <span class="quick-mine__tags">
                  <span :if={item.org} class="quick-mine__tag is-org">{gettext("Organizas")}</span>
                  <span :if={item.me} class="quick-mine__tag is-done">{gettext("Ya lo sabes")}</span>
                  <span :if={not item.me and not item.org} class="quick-mine__tag">
                    {gettext("Por descubrir")}
                  </span>
                </span>
                <.icon name="hero-chevron-right-mini" class="quick-mine__arrow size-5" />
              </.link>
            </li>
          </ul>
          <p class="quick-mine__note">
            {gettext("Solo en este navegador: si lo borras o cambias de móvil, usa el enlace.")}
          </p>
          <script :type={Phoenix.LiveView.ColocatedHook} name=".QuickDrawList">
            // Lista los sorteos guardados por /s/:slug (claves «quick-draw:<slug>»)
            // y borra los que el servidor ya no conoce.
            export default {
              mounted() { this.load() },
              reconnected() { this.load() },
              load() {
                const prefix = "quick-draw:"
                const draws = []
                try {
                  for(let i = 0; i < localStorage.length; i++){
                    const key = localStorage.key(i)
                    if(!key || !key.startsWith(prefix)) continue
                    let data = {}
                    try { data = JSON.parse(localStorage.getItem(key) || "{}") || {} } catch(_e) {}
                    draws.push({slug: key.slice(prefix.length), me: !!data.me, org: !!data.org, seen: Number(data.seen) || 0})
                  }
                } catch(_e) { return }
                if(draws.length === 0) return
                this.pushEvent("my_draws", {draws}, ({gone}) => {
                  for(const slug of gone || []){
                    try { localStorage.removeItem(prefix + slug) } catch(_e) {}
                  }
                })
              }
            }
          </script>
        </section>

        <ol class="wizard__steps" aria-label={gettext("Pasos")}>
          <li
            :for={
              {n, label} <- [
                {1, gettext("Quién juega")},
                {2, gettext("Bloqueos")},
                {3, gettext("Detalles")}
              ]
            }
            class={["wizard__step", n == @step && "is-current", n < @step && "is-done"]}
            aria-current={n == @step && "step"}
          >
            <button
              type="button"
              class="wizard__step-btn"
              id={"quick-step-#{n}"}
              phx-click="goto"
              phx-value-step={n}
              disabled={n >= @step}
            >
              <span class="wizard__step-no">
                <%= if n < @step do %>
                  <.icon name="hero-check-mini" class="size-4" />
                <% else %>
                  {n}
                <% end %>
              </span>
              <span class="wizard__step-label">{label}</span>
            </button>
          </li>
        </ol>

        <section class="wizard__card" id={"quick-card-#{@step}"}>
          <%= case @step do %>
            <% 1 -> %>
              <.people_step people={@people} focus={@focus} errors={@errors} names={@names} />
            <% 2 -> %>
              <.blocks_step names={@names} rules={@rules} errors={@errors} />
            <% 3 -> %>
              <.details_step form={@form} names={@names} rules={@rules} />
          <% end %>
        </section>

        <ul class="wizard__facts">
          <li>
            <.icon name="hero-lock-closed" class="size-4" />
            {gettext("Se sortea en el servidor: tampoco tú verás las parejas.")}
          </li>
          <li>
            <.icon name="hero-finger-print" class="size-4" />
            {gettext("Cada nombre se descubre una sola vez y el móvil lo recuerda.")}
          </li>
          <li>
            <.icon name="hero-chat-bubble-left-right" class="size-4" />
            <span>
              {gettext("¿Queréis chat anónimo y wishlists?")}
              <.link href={~p"/users/register"} id="quick-new-groups-link">
                {gettext("Crea un grupo")}
              </.link>
            </span>
          </li>
        </ul>
      </div>
    </Layouts.app>
    """
  end

  ## Paso 1: quién juega

  attr :people, :list, required: true
  attr :focus, :any, required: true
  attr :errors, :list, required: true
  attr :names, :list, required: true

  defp people_step(assigns) do
    ~H"""
    <div class="wizard__body">
      <div>
        <h2 class="wizard__title">{gettext("¿Quién juega?")}</h2>
        <p class="wizard__hint">
          {gettext("Un nombre por casilla. Incluye el tuyo si juegas.")}
        </p>
      </div>

      <.form for={%{}} as={:quick_draw} id="quick-people-form" phx-change="change" phx-submit="enter">
        <ol class="person-list" id="quick-people">
          <li :for={{name, i} <- Enum.with_index(@people)} class="person-row">
            <label for={"quick-person-#{i}"} class="person-row__no">{i + 1}</label>
            <input
              type="text"
              id={"quick-person-#{i}"}
              name="quick_draw[participants][]"
              value={name}
              class="input person-row__input"
              placeholder={placeholder(i)}
              autocomplete="off"
              autocapitalize="words"
              enterkeyhint="next"
              maxlength="400"
              phx-mounted={i == @focus && JS.focus()}
            />
            <button
              :if={length(@people) > 3}
              type="button"
              class="person-row__remove"
              id={"quick-person-remove-#{i}"}
              phx-click="remove_person"
              phx-value-index={i}
              aria-label={gettext("Quitar")}
            >
              <.icon name="hero-x-mark" class="size-4" />
            </button>
          </li>
        </ol>
        <%!-- Para que Enter en una casilla envíe el formulario (abre otra). --%>
        <button type="submit" class="sr-only" tabindex="-1" aria-hidden="true">
          {gettext("Añadir persona")}
        </button>
        <button type="button" class="person-add" id="quick-person-add" phx-click="add_person">
          <.icon name="hero-plus" class="size-4" /> {gettext("Añadir persona")}
        </button>
      </.form>

      <p class="wizard__hint">
        <.icon name="hero-clipboard-document-list" class="size-4" />
        {gettext("¿Tienes la lista en un mensaje? Pégala en una casilla, separada por comas.")}
      </p>

      <.step_errors errors={@errors} />

      <footer class="wizard__foot">
        <span class="wizard__count" id="quick-people-count">
          {ngettext("1 persona", "%{count} personas", length(@names))}
        </span>
        <button type="button" class="btn btn-primary" id="quick-next-1" phx-click="next">
          {gettext("Siguiente")} <.icon name="hero-arrow-right" class="size-4" />
        </button>
      </footer>
    </div>
    """
  end

  ## Paso 2: bloqueos

  attr :names, :list, required: true
  attr :rules, :list, required: true
  attr :errors, :list, required: true

  defp blocks_step(assigns) do
    ~H"""
    <div class="wizard__body">
      <div>
        <h2 class="wizard__title">{gettext("¿Algún bloqueo?")}</h2>
        <p class="wizard__hint">
          {gettext(
            "Opcional. Por ejemplo, que una pareja no se regale entre sí. El sorteo los cumplirá todos."
          )}
        </p>
      </div>

      <.form for={%{}} as={:quick_draw} id="quick-blocks-form" phx-change="change">
        <%= if @rules == [] do %>
          <p class="block-empty" id="quick-blocks-empty">
            {gettext("Sin bloqueos: a cualquiera le puede tocar cualquiera.")}
          </p>
        <% else %>
          <ul class="block-list" id="quick-blocks">
            <li :for={{rule, i} <- Enum.with_index(@rules)} class="block-rule" id={"quick-block-#{i}"}>
              <div class="block-rule__pair">
                <select
                  name={"quick_draw[exclusions][#{i}][giver]"}
                  id={"quick-block-#{i}-giver"}
                  class="select block-rule__select"
                  aria-label={gettext("Quién")}
                >
                  {Phoenix.HTML.Form.options_for_select(name_options(@names), rule["giver"])}
                </select>
                <span class="block-rule__verb">
                  {if both?(rule), do: gettext("y"), else: gettext("no regala a")}
                </span>
                <select
                  name={"quick_draw[exclusions][#{i}][receiver]"}
                  id={"quick-block-#{i}-receiver"}
                  class="select block-rule__select"
                  aria-label={gettext("A quién")}
                >
                  {Phoenix.HTML.Form.options_for_select(name_options(@names), rule["receiver"])}
                </select>
                <span :if={both?(rule)} class="block-rule__verb">
                  {gettext("no se regalan entre sí")}
                </span>
              </div>
              <div class="block-rule__foot">
                <label class="block-rule__both">
                  <input type="hidden" name={"quick_draw[exclusions][#{i}][both]"} value="false" />
                  <input
                    type="checkbox"
                    class="switch"
                    name={"quick_draw[exclusions][#{i}][both]"}
                    id={"quick-block-#{i}-both"}
                    value="true"
                    checked={both?(rule)}
                  />
                  <span>{gettext("En los dos sentidos")}</span>
                </label>
                <button
                  type="button"
                  class="btn btn-ghost btn-sm"
                  id={"quick-block-remove-#{i}"}
                  phx-click="remove_rule"
                  phx-value-index={i}
                >
                  <.icon name="hero-trash" class="size-4" /> {gettext("Quitar")}
                </button>
              </div>
            </li>
          </ul>
        <% end %>
      </.form>

      <button type="button" class="person-add" id="quick-block-add" phx-click="add_rule">
        <.icon name="hero-no-symbol" class="size-4" /> {gettext("Añadir bloqueo")}
      </button>

      <p :if={@rules != [] and @errors == []} class="block-status" id="quick-blocks-ok">
        <.icon name="hero-check-circle" class="size-5" />
        {gettext("Perfecto: hay sorteo posible con estos bloqueos.")}
      </p>
      <.step_errors errors={@errors} />

      <footer class="wizard__foot">
        <button
          type="button"
          class="btn btn-ghost"
          id="quick-back-2"
          phx-click="goto"
          phx-value-step="1"
        >
          <.icon name="hero-arrow-left" class="size-4" /> {gettext("Atrás")}
        </button>
        <button type="button" class="btn btn-primary" id="quick-next-2" phx-click="next">
          {if @rules == [], do: gettext("Sin bloqueos, seguir"), else: gettext("Siguiente")}
          <.icon name="hero-arrow-right" class="size-4" />
        </button>
      </footer>
    </div>
    """
  end

  ## Paso 3: detalles

  attr :form, Phoenix.HTML.Form, required: true
  attr :names, :list, required: true
  attr :rules, :list, required: true

  defp details_step(assigns) do
    ~H"""
    <div class="wizard__body">
      <div>
        <h2 class="wizard__title">{gettext("Últimos detalles")}</h2>
        <p class="wizard__hint">
          {ngettext("1 persona", "%{count} personas", length(@names))}
          <span :if={@rules != []}>
            · {ngettext("1 bloqueo", "%{count} bloqueos", length(@rules))}
          </span>
        </p>
      </div>

      <.form
        for={@form}
        id="quick-draw-form"
        phx-change="change"
        phx-submit="save"
        class="wizard__fields"
      >
        <.input
          field={@form[:name]}
          type="text"
          label={gettext("Nombre del sorteo")}
          placeholder={gettext("Amigos Navidad 2026")}
          maxlength="60"
          required
        />

        <fieldset class="wizard__group">
          <legend class="wizard__legend">
            {gettext("Presupuesto y entrega")}
            <span>{gettext("opcional")}</span>
          </legend>
          <div class="wizard__row wizard__row--budget">
            <.input
              field={@form[:budget_amount]}
              type="number"
              label={gettext("Presupuesto")}
              step="0.01"
              min="0"
              inputmode="decimal"
              placeholder={gettext("20")}
            />
            <.input
              field={@form[:budget_currency]}
              type="select"
              label={gettext("Moneda")}
              options={QuickDraw.currencies()}
            />
          </div>
          <div class="wizard__row">
            <.input field={@form[:exchange_date]} type="date" label={gettext("Fecha de entrega")} />
            <.input
              field={@form[:exchange_place]}
              type="text"
              label={gettext("Lugar")}
              placeholder={gettext("Casa de la abuela")}
              maxlength="120"
            />
          </div>
        </fieldset>

        <.input
          type="textarea"
          field={@form[:notes]}
          label={gettext("Normas o ideas para todos (opcional)")}
          placeholder={gettext("Nada de calcetines. Se abren después de cenar.")}
          rows="3"
          maxlength="500"
        />

        <footer class="wizard__foot">
          <button
            type="button"
            class="btn btn-ghost"
            id="quick-back-3"
            phx-click="goto"
            phx-value-step="2"
          >
            <.icon name="hero-arrow-left" class="size-4" /> {gettext("Atrás")}
          </button>
          <button
            type="submit"
            id="quick-draw-submit"
            class="btn btn-primary btn-lg"
            phx-disable-with={gettext("Sorteando…")}
          >
            <.icon name="hero-sparkles" class="size-5" /> {gettext("Sortear y crear enlace")}
          </button>
        </footer>
      </.form>
    </div>
    """
  end

  attr :errors, :list, required: true

  defp step_errors(assigns) do
    ~H"""
    <div :if={@errors != []} class="wizard__error" id="quick-step-error" role="alert">
      <.icon name="hero-exclamation-circle" class="size-5" />
      <p :for={error <- @errors} class="m-0">{error}</p>
    </div>
    """
  end

  ## Ciclo de vida

  @impl true
  def mount(_params, session, socket) do
    locale = socket.assigns[:locale] || "es"

    {:ok,
     socket
     |> assign(
       page_title: Seo.title(:quick_draw, locale),
       seo_page: :quick_draw,
       client_key: ClientIp.key(session["client_ip"]),
       step: 1,
       focus: nil,
       show_errors: false,
       params: %{
         "participants" => List.duplicate("", @min_rows),
         "exclusions" => [],
         "budget_currency" => "EUR"
       },
       my_draws_count: 0
     )
     |> stream_configure(:my_draws, dom_id: &"quick-mine-#{&1.slug}")
     |> stream(:my_draws, [])
     |> refresh()}
  end

  @max_my_draws 30

  # Sorteos guardados en el navegador: `[%{slug, me, org, seen}]`. Responde
  # con los que ya no existen para que el navegador los olvide.
  @impl true
  def handle_event("my_draws", %{"draws" => draws}, socket) when is_list(draws) do
    entries =
      draws
      |> Enum.flat_map(fn
        %{"slug" => slug} = entry when is_binary(slug) ->
          [
            %{
              slug: slug,
              me: entry["me"] == true,
              org: entry["org"] == true,
              seen: if(is_number(entry["seen"]), do: entry["seen"], else: 0)
            }
          ]

        _other ->
          []
      end)
      |> Enum.uniq_by(& &1.slug)
      |> Enum.sort_by(& &1.seen, :desc)
      |> Enum.take(@max_my_draws)

    found = QuickDraws.summaries(Enum.map(entries, & &1.slug))

    items =
      for entry <- entries, summary = found[entry.slug], do: Map.merge(entry, summary)

    gone = for entry <- entries, not Map.has_key?(found, entry.slug), do: entry.slug

    {:reply, %{gone: gone},
     socket
     |> assign(:my_draws_count, length(items))
     |> stream(:my_draws, items, reset: true)}
  end

  def handle_event("my_draws", _params, socket), do: {:reply, %{gone: []}, socket}

  def handle_event("change", %{"quick_draw" => incoming}, socket) do
    incoming =
      incoming
      |> Map.reject(fn {key, _} -> String.starts_with?(key, "_") end)
      |> normalize_rules()

    {:noreply, socket |> update(:params, &Map.merge(&1, incoming)) |> refresh()}
  end

  def handle_event("change", _params, socket), do: {:noreply, socket}

  # Enter en una casilla: si la última tiene nombre, abre otra.
  def handle_event("enter", params, socket) do
    {:noreply, socket} = handle_event("change", params, socket)

    if List.last(people(socket)) in [nil, ""],
      do: {:noreply, socket},
      else: handle_event("add_person", %{}, socket)
  end

  def handle_event("add_person", _params, socket) do
    people = people(socket)

    if length(people) >= QuickDraw.max_participants() do
      {:noreply, socket}
    else
      {:noreply,
       socket
       |> put_param("participants", people ++ [""])
       |> assign(focus: length(people))
       |> refresh()}
    end
  end

  def handle_event("remove_person", %{"index" => index}, socket) do
    people = List.delete_at(people(socket), String.to_integer(index))

    {:noreply,
     socket |> put_param("participants", pad(people)) |> assign(focus: nil) |> refresh()}
  end

  def handle_event("add_rule", _params, socket) do
    rules = rules(socket) ++ [%{"giver" => "", "receiver" => "", "both" => "true"}]
    {:noreply, socket |> put_param("exclusions", rules) |> refresh()}
  end

  def handle_event("remove_rule", %{"index" => index}, socket) do
    rules = List.delete_at(rules(socket), String.to_integer(index))
    {:noreply, socket |> put_param("exclusions", rules) |> refresh()}
  end

  def handle_event("goto", %{"step" => step}, socket) do
    step = String.to_integer(step)

    if step in 1..3 and step < socket.assigns.step,
      do: {:noreply, socket |> assign(step: step, show_errors: false, focus: nil) |> refresh()},
      else: {:noreply, socket}
  end

  def handle_event("next", _params, socket) do
    socket =
      if socket.assigns.step == 1 do
        # Parte las casillas con varios nombres y quita las vacías.
        names = QuickDraw.participant_names(people(socket))
        put_param(socket, "participants", pad(names))
      else
        socket
      end

    socket = refresh(socket)

    if step_errors(socket.assigns.changeset, socket.assigns.step) == [] do
      {:noreply, socket |> assign(step: socket.assigns.step + 1, show_errors: false) |> refresh()}
    else
      {:noreply, socket |> assign(show_errors: true) |> refresh()}
    end
  end

  def handle_event("save", %{"quick_draw" => incoming}, socket) do
    incoming = Map.reject(incoming, fn {key, _} -> String.starts_with?(key, "_") end)
    socket = socket |> update(:params, &Map.merge(&1, incoming)) |> refresh()

    opts = [locale: socket.assigns[:locale], client_key: socket.assigns.client_key]

    case QuickDraws.create_draw(socket.assigns.params, opts) do
      {:ok, %{draw: draw, admin_key: admin_key}} ->
        # Recarga completa (no push_navigate) para que el fragmento llegue
        # tal cual a la página y su hook guarde la clave en el navegador.
        {:noreply,
         socket
         |> put_flash(:info, gettext("¡Sorteo hecho! Comparte el enlace con el grupo."))
         |> redirect(to: ~p"/s/#{draw.slug}" <> "#org=" <> admin_key)}

      {:error, :rate_limited} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gettext(
             "Se han creado muchos sorteos desde esta conexión. Espera un rato y vuelve a intentarlo."
           )
         )}

      {:error, changeset} ->
        # Si el fallo es de un paso anterior, vuelve a ese paso.
        step = Enum.find([1, 2], 3, &(step_errors(changeset, &1) != []))

        {:noreply,
         socket
         |> assign(step: step, show_errors: true)
         |> put_flash(:error, GC.changeset_flash(changeset))
         |> refresh()}
    end
  end

  ## Estado

  defp people(socket), do: socket.assigns.params["participants"] || []
  defp rules(socket), do: socket.assigns.params["exclusions"] || []

  defp put_param(socket, key, value), do: update(socket, :params, &Map.put(&1, key, value))

  defp pad(list) when length(list) >= @min_rows, do: list
  defp pad(list), do: list ++ List.duplicate("", @min_rows - length(list))

  defp normalize_rules(%{"exclusions" => %{} = indexed} = incoming) do
    rules =
      indexed
      |> Enum.sort_by(fn {index, _} -> String.to_integer(index) end)
      |> Enum.map(fn {_, rule} -> Map.take(rule, ["giver", "receiver", "both"]) end)

    Map.put(incoming, "exclusions", rules)
  end

  defp normalize_rules(incoming), do: incoming

  defp refresh(socket) do
    changeset =
      socket.assigns.params
      |> QuickDraws.change_draw()
      |> Map.put(:action, :validate)

    step = socket.assigns.step
    names = QuickDraw.participant_names(people(socket))

    # Los bloqueos se validan en vivo; el resto, al intentar avanzar.
    errors =
      if socket.assigns.show_errors or (step == 2 and rules(socket) != []),
        do: step_errors(changeset, step),
        else: []

    assign(socket,
      changeset: changeset,
      form: to_form(changeset),
      people: people(socket),
      rules: rules(socket),
      names: names,
      errors: errors
    )
  end

  defp step_errors(changeset, step) do
    fields =
      case step do
        1 -> [:participants]
        2 -> [:exclusions]
        3 -> [:name, :budget_amount, :budget_currency, :exchange_place, :notes, :exchange_date]
      end

    for {field, error} <- changeset.errors, field in fields do
      CoreComponents.translate_error(error)
    end
  end

  defp both?(rule), do: rule["both"] in [true, "true"]

  defp name_options(names), do: [{gettext("Elige…"), ""} | Enum.map(names, &{&1, &1})]

  defp placeholder(0), do: gettext("Ej: Marta")
  defp placeholder(1), do: gettext("Ej: Luis")
  defp placeholder(2), do: gettext("Ej: Noa")
  defp placeholder(_), do: gettext("Otro nombre")
end
