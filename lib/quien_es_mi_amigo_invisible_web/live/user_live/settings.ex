defmodule QuienEsMiAmigoInvisibleWeb.UserLive.Settings do
  @moduledoc """
  "Mi cuenta": perfil (nombre visible), email y contraseña en una sola
  página. Se sirve en `/users/settings` y en `/users/profile`.

  El nombre se puede cambiar siempre. Email y contraseña exigen haber
  iniciado sesión hace poco (sudo): si no, esas dos secciones muestran un
  aviso para confirmar identidad y los eventos de guardado se rechazan.
  """

  use QuienEsMiAmigoInvisibleWeb, :live_view

  alias QuienEsMiAmigoInvisible.Accounts

  @sudo_minutes -10

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <div class="account">
        <.link navigate={~p"/dashboard"} class="back-link">
          <.icon name="hero-arrow-left" class="size-4" /> {gettext("Mis grupos")}
        </.link>
        <.header>
          {gettext("Mi cuenta")}
          <:subtitle>{gettext("Tu nombre visible, tu email y tu contraseña.")}</:subtitle>
        </.header>

        <div class="account__grid">
          <aside class="account__aside">
            <div class="id-card" id="profile-card">
              <span class="id-card__avatar" aria-hidden="true">
                {initial(@current_scope.user.name)}
              </span>
              <div class="min-w-0">
                <p class="id-card__name">{@current_scope.user.name}</p>
                <p class="id-card__email">{@current_scope.user.email}</p>
              </div>
              <span class="id-card__note">{gettext("Así te ven en tus grupos")}</span>
            </div>
            <p class="account__hint">
              <.icon name="hero-eye-slash" class="size-4 shrink-0" />
              {gettext("Tu email nunca se enseña a los demás: solo ven tu nombre y tu inicial.")}
            </p>
          </aside>

          <div class="account__sections">
            <.form
              for={@profile_form}
              id="profile-form"
              phx-submit="save"
              phx-change="validate"
              class="surface form-grid"
            >
              <h2 class="section-heading cluster gap-2">
                <.icon name="hero-user-circle" class="size-5 text-clay" /> {gettext("Perfil")}
              </h2>
              <.input
                field={@profile_form[:name]}
                type="text"
                label={gettext("Nombre visible")}
                autocomplete="nickname"
                spellcheck="false"
                required
              />
              <p class="m-0 -mt-2 text-sm text-ink-soft">
                {gettext("Es el nombre que verán los demás en tus grupos.")}
              </p>
              <div>
                <.button phx-disable-with={gettext("Guardando...")} class="btn btn-primary">
                  {gettext("Guardar cambios")}
                </.button>
              </div>
            </.form>

            <%= if @sudo? do %>
              <.form
                for={@email_form}
                id="email-form"
                phx-submit="update_email"
                phx-change="validate_email"
                class="surface form-grid"
              >
                <h2 class="section-heading cluster gap-2">
                  <.icon name="hero-envelope" class="size-5 text-clay" /> {gettext("Email")}
                </h2>
                <.input
                  field={@email_form[:email]}
                  type="email"
                  label={gettext("Email")}
                  autocomplete="username"
                  spellcheck="false"
                  required
                />
                <p class="m-0 -mt-2 text-sm text-ink-soft">
                  {gettext(
                    "Te enviaremos un enlace de confirmación a la nueva dirección antes de aplicarlo."
                  )}
                </p>
                <div>
                  <.button variant="primary" phx-disable-with={gettext("Cambiando...")}>
                    {gettext("Cambiar email")}
                  </.button>
                </div>
              </.form>

              <.form
                for={@password_form}
                id="password-form"
                action={~p"/users/update-password"}
                method="post"
                phx-change="validate_password"
                phx-submit="update_password"
                phx-trigger-action={@trigger_submit}
                class="surface form-grid"
              >
                <h2 class="section-heading cluster gap-2">
                  <.icon name="hero-key" class="size-5 text-clay" /> {gettext("Contraseña")}
                </h2>
                <input
                  name={@password_form[:email].name}
                  type="hidden"
                  id="hidden_user_email"
                  spellcheck="false"
                  value={@current_email}
                />
                <.input
                  field={@password_form[:password]}
                  type="password"
                  label={gettext("Contraseña nueva")}
                  autocomplete="new-password"
                  spellcheck="false"
                  required
                />
                <p class="password-hint -mt-2">
                  {gettext("Mínimo 8 caracteres, con al menos una letra y un número.")}
                </p>
                <.input
                  field={@password_form[:password_confirmation]}
                  type="password"
                  label={gettext("Confirmar contraseña nueva")}
                  autocomplete="new-password"
                  spellcheck="false"
                />
                <div>
                  <.button variant="primary" phx-disable-with={gettext("Guardando...")}>
                    {gettext("Guardar contraseña")}
                  </.button>
                </div>
              </.form>
            <% else %>
              <section class="surface account__locked" id="security-locked">
                <span class="account__lock" aria-hidden="true">
                  <.icon name="hero-lock-closed" class="size-6" />
                </span>
                <div class="stack gap-1">
                  <h2 class="section-heading">{gettext("Email y contraseña")}</h2>
                  <p class="m-0 text-sm text-ink-soft">
                    {gettext(
                      "Por seguridad, para cambiar el email o la contraseña tienes que confirmar que eres tú (entrar de nuevo)."
                    )}
                  </p>
                </div>
                <.link href={~p"/users/log-in"} id="reauth-link" class="btn btn-primary">
                  {gettext("Confirmar que soy yo")} <.icon name="hero-arrow-right" class="size-4" />
                </.link>
              </section>
            <% end %>
          </div>
        </div>
      </div>
    </Layouts.app>
    """
  end

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    socket =
      case Accounts.update_user_email(socket.assigns.current_scope.user, token) do
        {:ok, _user} ->
          put_flash(socket, :info, gettext("Email cambiado correctamente."))

        {:error, _} ->
          put_flash(
            socket,
            :error,
            gettext("El enlace para cambiar el email es inválido o ha caducado.")
          )
      end

    {:ok, push_navigate(socket, to: ~p"/users/settings")}
  end

  def mount(_params, _session, socket) do
    user = socket.assigns.current_scope.user
    email_changeset = Accounts.change_user_email(user, %{}, validate_unique: false)
    password_changeset = Accounts.change_user_password(user, %{}, hash_password: false)

    socket =
      socket
      |> assign(:page_title, gettext("Mi cuenta"))
      |> assign(:sudo?, Accounts.sudo_mode?(user, @sudo_minutes))
      |> assign(:current_email, user.email)
      |> assign(:profile_form, to_form(Accounts.change_user_profile(user), as: "user"))
      |> assign(:email_form, to_form(email_changeset))
      |> assign(:password_form, to_form(password_changeset))
      |> assign(:trigger_submit, false)

    {:ok, socket}
  end

  # ------------------------------------------------------------------
  # Perfil (siempre disponible)
  # ------------------------------------------------------------------

  @impl true
  def handle_event("validate", %{"user" => user_params}, socket) do
    changeset =
      socket.assigns.current_scope.user
      |> Accounts.change_user_profile(user_params)
      |> Map.put(:action, :validate)

    {:noreply, assign(socket, profile_form: to_form(changeset, as: "user"))}
  end

  def handle_event("save", %{"user" => %{"name" => _} = user_params}, socket) do
    user = socket.assigns.current_scope.user

    case Accounts.update_user_profile(user, user_params) do
      {:ok, user} ->
        scope = %{socket.assigns.current_scope | user: user}

        {:noreply,
         socket
         |> assign(:current_scope, scope)
         |> assign(:profile_form, to_form(Accounts.change_user_profile(user), as: "user"))
         |> put_flash(:info, gettext("Perfil actualizado correctamente."))}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, profile_form: to_form(changeset, as: "user", action: :update))}
    end
  end

  # ------------------------------------------------------------------
  # Email y contraseña (solo en modo sudo)
  # ------------------------------------------------------------------

  def handle_event("validate_email", %{"user" => user_params}, socket) do
    email_form =
      socket.assigns.current_scope.user
      |> Accounts.change_user_email(user_params, validate_unique: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, email_form: email_form)}
  end

  def handle_event("update_email", %{"user" => user_params}, socket) do
    user = socket.assigns.current_scope.user

    if Accounts.sudo_mode?(user) do
      case Accounts.change_user_email(user, user_params) do
        %{valid?: true} = changeset ->
          Ecto.Changeset.apply_action!(changeset, :insert)
          |> Accounts.deliver_user_update_email_instructions(
            user.email,
            &QuienEsMiAmigoInvisibleWeb.Locale.url_for(
              user.preferred_locale,
              ~p"/users/settings/confirm-email/#{&1}"
            )
          )
          |> case do
            {:ok, _email} ->
              info = gettext("Hemos enviado un enlace de confirmación a la nueva dirección.")
              {:noreply, put_flash(socket, :info, info)}

            {:error, _reason} ->
              error =
                gettext(
                  "No hemos podido enviar el email de confirmación. Inténtalo de nuevo en unos minutos."
                )

              {:noreply, put_flash(socket, :error, error)}
          end

        changeset ->
          {:noreply, assign(socket, email_form: to_form(changeset, action: :insert))}
      end
    else
      {:noreply, reauth_required(socket)}
    end
  end

  def handle_event("validate_password", %{"user" => user_params}, socket) do
    password_form =
      socket.assigns.current_scope.user
      |> Accounts.change_user_password(user_params, hash_password: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, password_form: password_form)}
  end

  def handle_event("update_password", %{"user" => user_params}, socket) do
    user = socket.assigns.current_scope.user

    if Accounts.sudo_mode?(user) do
      case Accounts.change_user_password(user, user_params) do
        %{valid?: true} = changeset ->
          {:noreply, assign(socket, trigger_submit: true, password_form: to_form(changeset))}

        changeset ->
          {:noreply, assign(socket, password_form: to_form(changeset, action: :insert))}
      end
    else
      {:noreply, reauth_required(socket)}
    end
  end

  defp reauth_required(socket) do
    socket
    |> assign(:sudo?, false)
    |> put_flash(
      :error,
      gettext("Debes volver a autenticarte para cambiar el email o la contraseña.")
    )
  end

  defp initial(name) when is_binary(name) do
    name
    |> String.trim()
    |> String.first()
    |> case do
      nil -> "?"
      first -> String.upcase(first)
    end
  end

  defp initial(_), do: "?"
end
