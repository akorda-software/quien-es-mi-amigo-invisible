defmodule QuienEsMiAmigoInvisibleWeb.UserLive.Login do
  use QuienEsMiAmigoInvisibleWeb, :live_view

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.auth_shell poster={gettext("Tu sorteo te espera.")}>
        <div>
          <.header>
            <p>{gettext("Iniciar sesión")}</p>
            <:subtitle>
              <%= if @current_scope do %>
                {gettext("Debes volver a autenticarte para realizar acciones sensibles en tu cuenta.")}
              <% else %>
                {gettext("¿No tienes cuenta?")} <.link
                  navigate={~p"/users/register"}
                  class="font-semibold text-brand hover:underline"
                  phx-no-format
                >{gettext("Regístrate")}</.link> {gettext("gratis.")}
              <% end %>
            </:subtitle>
          </.header>
        </div>

        <div :if={local_mail_adapter?()} class="alert alert-info">
          <.icon name="hero-information-circle" class="size-6 shrink-0" />
          <div>
            <p>{gettext("Estás usando el adaptador de email local.")}</p>
            <p>
              {gettext("Para ver los correos enviados, visita")}
              <.link href="/dev/mailbox" class="underline">{gettext("el buzón local")}</.link>.
            </p>
          </div>
        </div>

        <.link href={~p"/auth/google"} class="btn btn-google w-full">
          <.google_mark /> {gettext("Continuar con Google")}
        </.link>

        <div class="divider">{gettext("o")}</div>

        <.form
          for={@form}
          id="login-form"
          action={~p"/users/log-in"}
          phx-update="ignore"
        >
          <.input
            field={@form[:email]}
            type="email"
            label={gettext("Email")}
            autocomplete="username"
            spellcheck="false"
            required
            phx-mounted={JS.focus()}
          />
          <.input
            field={@form[:password]}
            type="password"
            label={gettext("Contraseña")}
            autocomplete="current-password"
            spellcheck="false"
          />
          <label class="label justify-start gap-2 cursor-pointer">
            <input
              type="checkbox"
              name={@form[:remember_me].name}
              value="true"
              class="checkbox checkbox-sm checkbox-primary"
              checked
            />
            <span class="label-text">{gettext("Mantener la sesión abierta en este dispositivo")}</span>
          </label>
          <.button class="btn btn-primary w-full" phx-disable-with={gettext("Entrando...")}>
            {gettext("Entrar")} <span aria-hidden="true">→</span>
          </.button>
        </.form>

        <div class="flex flex-col items-center gap-2 text-center">
          <.link
            navigate={~p"/users/reset-password"}
            class="text-sm opacity-70 hover:opacity-100 underline"
          >
            {gettext("He olvidado mi contraseña")}
          </.link>
          <.link
            id="resend-confirmation-link"
            navigate={~p"/users/confirm"}
            class="text-sm opacity-70 hover:opacity-100 underline"
          >
            {gettext("¿No te ha llegado el email de confirmación?")}
          </.link>
        </div>
      </.auth_shell>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    email =
      Phoenix.Flash.get(socket.assigns.flash, :email) ||
        get_in(socket.assigns, [:current_scope, Access.key(:user), Access.key(:email)]) ||
        ""

    form = to_form(%{"email" => email}, as: "user")

    {:ok, assign(socket, form: form)}
  end

  defp local_mail_adapter? do
    Application.get_env(:quien_es_mi_amigo_invisible, QuienEsMiAmigoInvisible.Mailer)[:adapter] ==
      Swoosh.Adapters.Local
  end
end
