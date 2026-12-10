defmodule QuienEsMiAmigoInvisibleWeb.UserLive.Registration do
  use QuienEsMiAmigoInvisibleWeb, :live_view

  alias QuienEsMiAmigoInvisible.Accounts
  alias QuienEsMiAmigoInvisible.Accounts.User

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.auth_shell poster={gettext("Monta el sorteo.")}>
        <div>
          <.header>
            {gettext("Crear una cuenta")}
            <:subtitle>
              {gettext("¿Ya tienes cuenta?")}
              <.link navigate={~p"/users/log-in"} class="font-semibold text-brand hover:underline">
                {gettext("Inicia sesión")}
              </.link>
            </:subtitle>
          </.header>
        </div>

        <.link href={~p"/auth/google"} class="btn btn-google w-full">
          <.google_mark /> {gettext("Continuar con Google")}
        </.link>

        <div class="divider">{gettext("o")}</div>

        <.form for={@form} id="registration-form" phx-submit="save" phx-change="validate">
          <.input
            field={@form[:name]}
            type="text"
            label={gettext("Nombre visible")}
            autocomplete="nickname"
            spellcheck="false"
            required
            phx-mounted={JS.focus()}
          />
          <.input
            field={@form[:email]}
            type="email"
            label={gettext("Email")}
            autocomplete="username"
            spellcheck="false"
            required
          />
          <.input
            field={@form[:password]}
            type="password"
            label={gettext("Contraseña")}
            autocomplete="new-password"
            spellcheck="false"
            required
          />
          <p class="password-hint" id="password-hint">
            {gettext("Mínimo 8 caracteres, con al menos una letra y un número.")}
          </p>
          <.input
            field={@form[:password_confirmation]}
            type="password"
            label={gettext("Repite la contraseña")}
            autocomplete="new-password"
            spellcheck="false"
            required
          />

          <.button phx-disable-with={gettext("Creando cuenta...")} class="btn btn-primary w-full">
            {gettext("Crear cuenta")}
          </.button>
        </.form>
      </.auth_shell>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, %{assigns: %{current_scope: %{user: user}}} = socket)
      when not is_nil(user) do
    {:ok, redirect(socket, to: QuienEsMiAmigoInvisibleWeb.UserAuth.signed_in_path(socket))}
  end

  def mount(_params, _session, socket) do
    changeset =
      Accounts.change_user_registration(%User{}, %{},
        hash_password: false,
        validate_unique: false
      )

    {:ok, assign_form(socket, changeset), temporary_assigns: [form: nil]}
  end

  @impl true
  def handle_event("save", %{"user" => user_params}, socket) do
    # El idioma de los emails de cuenta es el del dominio de registro.
    case Accounts.register_user(user_params, locale: socket.assigns.locale) do
      {:ok, user} ->
        delivery =
          Accounts.deliver_user_confirmation_instructions(
            user,
            &QuienEsMiAmigoInvisibleWeb.Locale.url_for(
              user.preferred_locale,
              ~p"/users/confirm/#{&1}"
            )
          )

        {:noreply,
         socket |> put_delivery_flash(delivery, user) |> push_navigate(to: ~p"/users/log-in")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign_form(socket, changeset)}
    end
  end

  def handle_event("validate", %{"user" => user_params}, socket) do
    changeset =
      Accounts.change_user_registration(%User{}, user_params,
        hash_password: false,
        validate_unique: false
      )

    {:noreply, assign_form(socket, Map.put(changeset, :action, :validate))}
  end

  defp put_delivery_flash(socket, {:ok, _email}, user) do
    put_flash(
      socket,
      :info,
      gettext("Hemos enviado un email a %{email} para confirmar tu cuenta.", email: user.email)
    )
  end

  # La cuenta ya existe: no se pierde nada, solo hay que pedir el email otra
  # vez (desde "Iniciar sesión" → reenviar confirmación) cuando se arregle.
  defp put_delivery_flash(socket, {:error, _reason}, _user) do
    put_flash(
      socket,
      :error,
      gettext(
        "Tu cuenta está creada, pero no hemos podido enviarte el email de confirmación. Pídelo de nuevo en unos minutos con «¿No te ha llegado el email de confirmación?», aquí debajo."
      )
    )
  end

  defp assign_form(socket, %Ecto.Changeset{} = changeset) do
    form = to_form(changeset, as: "user")
    assign(socket, form: form)
  end
end
