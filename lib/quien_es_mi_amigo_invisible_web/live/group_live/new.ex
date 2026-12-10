defmodule QuienEsMiAmigoInvisibleWeb.GroupLive.New do
  @moduledoc """
  Crear un grupo (SPEC 3 y 12): nombre, modalidad con radios explicados
  y opcionales (presupuesto / fecha / wishlist) con toggles.
  """

  use QuienEsMiAmigoInvisibleWeb, :live_view

  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisible.Groups.Group
  alias QuienEsMiAmigoInvisibleWeb.GroupComponents, as: GC

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="create">
        <.link navigate={~p"/dashboard"} class="back-link">
          <.icon name="hero-arrow-left" class="size-4" /> {gettext("Mis grupos")}
        </.link>
        <.header>
          {gettext("Crear grupo")}
          <:subtitle>
            {gettext("Cuatro pasos y a invitar. La modalidad no se puede cambiar después.")}
          </:subtitle>
        </.header>

        <div class="create__grid">
          <.form
            for={@form}
            id="group-form"
            phx-submit="save"
            phx-change="validate"
            class="create__form"
          >
            <section class="form-step">
              <span class="form-step__no" aria-hidden="true">1</span>
              <div class="form-step__body">
                <h2 class="form-step__title">{gettext("Ponle nombre")}</h2>
                <.input
                  field={@form[:name]}
                  type="text"
                  label={gettext("Nombre del grupo")}
                  placeholder={gettext("Familia Navidad 2026")}
                  maxlength="60"
                  required
                />
              </div>
            </section>

            <section class="form-step">
              <span class="form-step__no" aria-hidden="true">2</span>
              <div class="form-step__body">
                <h2 class="form-step__title">{gettext("Elige cómo se juega")}</h2>
                <GC.mode_picker field={@form[:mode]} />
              </div>
            </section>

            <section class="form-step">
              <span class="form-step__no" aria-hidden="true">3</span>
              <div class="form-step__body">
                <h2 class="form-step__title">{gettext("Dales la bienvenida")}</h2>
                <.input
                  type="textarea"
                  field={@form[:welcome_message]}
                  label={gettext("Mensaje de bienvenida (opcional)")}
                  placeholder={gettext("Lo verán los invitados en el lobby")}
                  rows="3"
                  maxlength="500"
                />
              </div>
            </section>

            <section class="form-step">
              <span class="form-step__no" aria-hidden="true">4</span>
              <div class="form-step__body">
                <h2 class="form-step__title">{gettext("Opcionales")}</h2>
                <p class="m-0 mb-2 text-sm text-ink-soft">
                  {gettext(
                    "Lo que no actives ni se mostrará. Podrás cambiarlo mientras no se sortee."
                  )}
                </p>

                <.input
                  type="checkbox"
                  class="switch"
                  field={@form[:budget_enabled]}
                  label={gettext("Pedir presupuesto")}
                />
                <div
                  :if={enabled?(@form[:budget_enabled])}
                  class="optional-fields form-grid sm:grid-cols-[1fr_auto] gap-3 items-start"
                >
                  <.input
                    field={@form[:budget_amount]}
                    type="number"
                    label={gettext("Importe orientativo")}
                    step="0.01"
                    min="0"
                    placeholder={gettext("30")}
                  />
                  <.input
                    field={@form[:budget_currency]}
                    type="select"
                    label={gettext("Moneda")}
                    options={[EUR: "EUR", USD: "USD", GBP: "GBP"]}
                  />
                </div>

                <.input
                  type="checkbox"
                  class="switch"
                  field={@form[:date_enabled]}
                  label={gettext("Pedir fecha y lugar de entrega")}
                />
                <div
                  :if={enabled?(@form[:date_enabled])}
                  class="optional-fields form-grid sm:grid-cols-2 gap-3 items-start"
                >
                  <.input
                    field={@form[:exchange_date]}
                    type="date"
                    label={gettext("Fecha de entrega")}
                  />
                  <.input
                    field={@form[:exchange_place]}
                    type="text"
                    label={gettext("Lugar")}
                    placeholder={gettext("Casa de la abuela")}
                    maxlength="120"
                  />
                </div>

                <.input
                  type="checkbox"
                  class="switch"
                  field={@form[:wishlist_enabled]}
                  label={
                    gettext(
                      "Activar wishlists privadas (cada uno apunta ideas; solo las ve quien le regala)"
                    )
                  }
                />
              </div>
            </section>
          </.form>

          <aside class="create__preview" aria-label={gettext("Vista previa de la invitación")}>
            <p class="create__preview-label">
              <.icon name="hero-eye" class="size-4" /> {gettext("Así verán la invitación")}
            </p>
            <div class="ticket ticket--preview" id="invitation-preview">
              <div class="cluster justify-between items-start gap-3">
                <h3 class="ticket__title">{preview_name(@form)}</h3>
                <GC.mode_badge mode={preview_mode(@form)} />
              </div>
              <p class="ticket__body">
                <strong>{@current_scope.user.name}</strong> {gettext("te ha invitado a jugar.")}
              </p>
              <p :if={present?(@form[:welcome_message].value)} class="ticket__quote">
                “{@form[:welcome_message].value}”
              </p>
              <div
                :if={enabled?(@form[:budget_enabled]) or enabled?(@form[:date_enabled])}
                class="ticket__meta"
              >
                <span :if={enabled?(@form[:budget_enabled])}>
                  <.icon name="hero-banknotes" class="size-4" />
                  {preview_budget(@form)}
                </span>
                <span :if={enabled?(@form[:date_enabled])}>
                  <.icon name="hero-calendar-days" class="size-4" />
                  {preview_date(@form)}
                  <span :if={present?(@form[:exchange_place].value)}>
                    · {@form[:exchange_place].value}
                  </span>
                </span>
              </div>
              <div class="ticket__actions" aria-hidden="true">
                <span class="btn btn-primary btn-ink btn-sm pointer-events-none">
                  <.icon name="hero-check" class="size-4" /> {gettext("Aceptar")}
                </span>
                <span class="btn btn-ghost btn-sm pointer-events-none">{gettext("Rechazar")}</span>
              </div>
            </div>
          </aside>

          <div class="create__actions">
            <.link navigate={~p"/dashboard"} class="btn btn-ghost button button--ghost">
              {gettext("Cancelar")}
            </.link>
            <button
              type="submit"
              form="group-form"
              class="btn btn-primary btn-lg button button--primary"
              phx-disable-with={gettext("Creando...")}
            >
              <.icon name="hero-sparkles" class="size-5" /> {gettext("Crear grupo")}
            </button>
          </div>
        </div>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: gettext("Crear grupo"),
       form: to_form(Groups.change_group(%Group{}))
     )}
  end

  @impl true
  def handle_event("validate", %{"group" => params}, socket) do
    {:noreply, assign(socket, form: to_form(Groups.change_group(%Group{}, params)))}
  end

  def handle_event("save", %{"group" => params}, socket) do
    # El idioma del grupo (emails de invitación) es el del dominio actual.
    case Groups.create_group(socket.assigns.current_scope, params, locale: socket.assigns.locale) do
      {:ok, %{group: group}} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Grupo creado. Invita a tu gente para empezar."))
         |> push_navigate(to: ~p"/groups/#{group.id}")}

      {:error, changeset} ->
        {:noreply,
         socket
         |> put_flash(:error, GC.changeset_flash(changeset))
         |> assign(form: to_form(changeset))}
    end
  end

  defp present?(value), do: is_binary(value) and String.trim(value) != ""

  defp preview_name(form) do
    if present?(form[:name].value), do: form[:name].value, else: gettext("Tu grupo")
  end

  defp preview_mode(form) do
    if form[:mode].value in ["clasica", "ciega"], do: form[:mode].value, else: "clasica"
  end

  defp preview_budget(form) do
    amount = form[:budget_amount].value
    amount = if amount in [nil, ""], do: "—", else: amount
    "#{amount} #{form[:budget_currency].value || "EUR"}"
  end

  defp preview_date(form) do
    case form[:exchange_date].value do
      %Date{} = date ->
        GC.format_date(date)

      value when is_binary(value) and value != "" ->
        case Date.from_iso8601(value) do
          {:ok, date} -> GC.format_date(date)
          _ -> gettext("Fecha por decidir")
        end

      _ ->
        gettext("Fecha por decidir")
    end
  end

  defp enabled?(field) do
    Phoenix.HTML.Form.normalize_value("checkbox", field.value) == true
  end
end
