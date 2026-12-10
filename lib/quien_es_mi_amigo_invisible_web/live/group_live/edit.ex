defmodule QuienEsMiAmigoInvisibleWeb.GroupLive.Edit do
  @moduledoc """
  Edición del grupo según su estado (SPEC 3.1/3.2):

    * `invitando`: nombre, opcionales y toggles (solo creador, pre-sorteo).
    * `sorteado`: solo fecha/lugar de entrega (anuncia el cambio por chat).
    * `cancelado`: nada editable.

  La modalidad es inmutable y jamás se envía desde aquí.
  """

  use QuienEsMiAmigoInvisibleWeb, :live_view

  alias QuienEsMiAmigoInvisible.Groups
  import QuienEsMiAmigoInvisibleWeb.GroupComponents, only: [mode_badge: 1, changeset_flash: 1]

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="create edit-group">
        <.link navigate={~p"/groups/#{@view.group.id}"} class="back-link">
          <.icon name="hero-arrow-left" class="size-4" /> {gettext("Volver al grupo")}
        </.link>
        <.header>
          {gettext("Editar grupo")}
        </.header>
        <div class="cluster gap-2 -mt-3">
          <span class="font-serif text-lg font-semibold">{@view.group.name}</span>
          <.mode_badge mode={@view.group.mode} />
        </div>

        <p :if={@view.group.status == "sorteado"} class="alert alert-info" id="postdraw-edit-notice">
          <.icon name="hero-information-circle" class="size-5" />
          {gettext(
            "El sorteo ya está hecho: tras él solo se puede cambiar la fecha y el lugar de entrega. El cambio se anunciará en todos los chats."
          )}
        </p>

        <.form
          for={@form}
          id="group-edit-form"
          phx-submit="save"
          phx-change="validate"
          class="surface form-grid edit-group__form"
        >
          <%= if @view.group.status == "invitando" do %>
            <.input
              field={@form[:name]}
              type="text"
              label={gettext("Nombre del grupo")}
              maxlength="60"
              required
            />

            <.input
              type="textarea"
              field={@form[:welcome_message]}
              label={gettext("Mensaje de bienvenida (opcional)")}
              rows="3"
              maxlength="500"
            />

            <div class="stack border-t border-paper-edge pt-4">
              <h2 class="section-heading">{gettext("Opcionales")}</h2>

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
            </div>
          <% end %>

          <div
            :if={date_fields?(@view, @form)}
            class="form-grid sm:grid-cols-2 gap-3 items-start border-t border-paper-edge pt-4"
          >
            <.input field={@form[:exchange_date]} type="date" label={gettext("Fecha de entrega")} />
            <.input
              field={@form[:exchange_place]}
              type="text"
              label={gettext("Lugar")}
              placeholder={gettext("Casa de la abuela")}
              maxlength="120"
            />
          </div>

          <div :if={@view.group.status == "invitando"} class="border-t border-paper-edge pt-4">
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

          <div class="cluster justify-end border-t border-paper-edge pt-4">
            <button
              type="submit"
              class="btn btn-primary button button--primary"
              phx-disable-with={gettext("Guardando...")}
            >
              {gettext("Guardar cambios")}
            </button>
          </div>
        </.form>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: gettext("Editar grupo"), view: nil, form: nil)}
  end

  @impl true
  def handle_params(%{"id" => id}, _uri, socket) do
    case Groups.get_group_view(socket.assigns.current_scope, id) do
      {:ok, %{group: %{created_by_me?: false}} = view} ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("Solo quien creó el grupo puede editarlo."))
         |> push_navigate(to: ~p"/groups/#{view.group.id}")}

      {:ok, %{group: %{status: "cancelado"}} = view} ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("Un grupo cancelado ya no se puede editar."))
         |> push_navigate(to: ~p"/groups/#{view.group.id}")}

      {:ok, view} ->
        {:noreply,
         assign(socket, view: view, form: to_form(Groups.change_group(group_struct(view))))}

      {:error, _reason} ->
        not_found(socket)
    end
  end

  @impl true
  def handle_event("validate", %{"group" => params}, socket) do
    {:noreply,
     assign(socket, form: to_form(Groups.change_group(group_struct(socket.assigns.view), params)))}
  end

  def handle_event("save", %{"group" => params}, socket) do
    case Groups.update_group(socket.assigns.current_scope, socket.assigns.view.group.id, params) do
      {:ok, _group} ->
        {:noreply,
         socket
         |> put_flash(:info, gettext("Cambios guardados."))
         |> push_navigate(to: ~p"/groups/#{socket.assigns.view.group.id}")}

      {:error, changeset} ->
        {:noreply,
         socket
         |> put_flash(:error, changeset_flash(changeset))
         |> assign(form: to_form(changeset))}
    end
  end

  defp not_found(socket) do
    {:noreply,
     socket
     |> put_flash(:error, gettext("Ese grupo no existe o no te pertenece."))
     |> push_navigate(to: ~p"/dashboard")}
  end

  # El changeset de edición necesita el struct con su estado para decidir
  # qué campos admite; reconstruimos el struct desde el DTO autorizado.
  defp group_struct(view) do
    g = view.group

    %Groups.Group{
      id: g.id,
      status: g.status,
      name: g.name,
      budget_enabled: g.budget_enabled,
      budget_amount: g.budget_amount,
      budget_currency: g.budget_currency,
      date_enabled: g.date_enabled,
      exchange_date: g.exchange_date,
      exchange_place: g.exchange_place,
      welcome_message: g.welcome_message,
      wishlist_enabled: g.wishlist_enabled
    }
  end

  defp enabled?(field) do
    Phoenix.HTML.Form.normalize_value("checkbox", field.value) == true
  end

  # En sorteado siempre se muestran fecha/lugar; en invitando solo si el
  # toggle está activado (o ya existían).
  defp date_fields?(%{group: %{status: "sorteado"}}, _form), do: true

  defp date_fields?(_view, form) do
    enabled?(form[:date_enabled])
  end
end
