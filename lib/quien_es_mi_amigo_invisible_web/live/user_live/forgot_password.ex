defmodule QuienEsMiAmigoInvisibleWeb.UserLive.ForgotPassword do
  use QuienEsMiAmigoInvisibleWeb, :live_view

  alias QuienEsMiAmigoInvisible.Accounts

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.auth_shell poster={gettext("Nos pasa a todos.")}>
        <div>
          <.header>
            {gettext("Recuperar contraseña")}
            <:subtitle>
              {gettext("Indica tu email y te enviaremos un enlace para restablecerla.")}
            </:subtitle>
          </.header>
        </div>

        <.form for={@form} id="reset-password-form" phx-submit="submit" phx-change="validate">
          <.input
            field={@form[:email]}
            type="email"
            label={gettext("Email")}
            autocomplete="username"
            spellcheck="false"
            required
            phx-mounted={JS.focus()}
          />
          <.button phx-disable-with={gettext("Enviando...")} class="btn btn-primary w-full">
            {gettext("Enviar enlace de recuperación")}
          </.button>
        </.form>

        <p class="text-center text-sm mt-4">
          <.link navigate={~p"/users/log-in"} class="opacity-70 hover:opacity-100 underline">
            {gettext("Volver a iniciar sesión")}
          </.link>
        </p>
      </.auth_shell>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    email = Phoenix.Flash.get(socket.assigns.flash, :email) || ""
    {:ok, assign(socket, form: to_form(%{"email" => email}, as: "user"))}
  end

  @impl true
  def handle_event("validate", %{"user" => %{"email" => email}}, socket) do
    {:noreply, assign(socket, form: to_form(%{"email" => email}, as: "user"))}
  end

  def handle_event("submit", %{"user" => %{"email" => email}}, socket) do
    if user = Accounts.get_user_by_email(email) do
      Accounts.deliver_user_reset_password_instructions(
        user,
        &QuienEsMiAmigoInvisibleWeb.Locale.url_for(
          user.preferred_locale,
          ~p"/users/reset-password/#{&1}"
        )
      )
    end

    # Mensaje genérico para evitar enumeración de cuentas.
    info =
      gettext(
        "Si tu email está registrado, recibirás un enlace para restablecer tu contraseña en unos momentos."
      )

    {:noreply,
     socket
     |> put_flash(:info, info)
     |> push_navigate(to: ~p"/users/log-in")}
  end
end
