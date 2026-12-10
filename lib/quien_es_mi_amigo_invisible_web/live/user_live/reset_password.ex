defmodule QuienEsMiAmigoInvisibleWeb.UserLive.ResetPassword do
  use QuienEsMiAmigoInvisibleWeb, :live_view

  alias QuienEsMiAmigoInvisible.Accounts

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.auth_shell poster={gettext("Nueva y secreta.")}>
        <div>
          <.header>
            {gettext("Restablecer contraseña")}
            <:subtitle>{gettext("Elige una contraseña nueva para tu cuenta")}</:subtitle>
          </.header>
        </div>

        <.form
          for={@form}
          id="reset-password-form"
          phx-submit="reset_password"
          phx-change="validate"
        >
          <input type="hidden" name="user[token]" value={@token} />
          <.input
            field={@form[:password]}
            type="password"
            label={gettext("Contraseña nueva")}
            autocomplete="new-password"
            spellcheck="false"
            required
          />
          <p class="password-hint">
            {gettext("Mínimo 8 caracteres, con al menos una letra y un número.")}
          </p>
          <.input
            field={@form[:password_confirmation]}
            type="password"
            label={gettext("Confirmar contraseña nueva")}
            autocomplete="new-password"
            spellcheck="false"
            required
          />

          <.button phx-disable-with={gettext("Restableciendo...")} class="btn btn-primary w-full">
            {gettext("Restablecer contraseña")}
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
  def mount(%{"token" => token}, _session, socket) do
    if user = Accounts.get_user_by_reset_password_token(token) do
      form =
        Accounts.change_user_password(user, %{}, hash_password: false)
        |> to_form(as: "user")

      {:ok, assign(socket, form: form, token: token)}
    else
      socket =
        socket
        |> put_flash(:error, gettext("El enlace de recuperación es inválido o ha caducado."))
        |> push_navigate(to: ~p"/users/log-in")

      {:ok, socket}
    end
  end

  @impl true
  def handle_event("reset_password", %{"user" => user_params}, socket) do
    case Accounts.reset_user_password(socket.assigns.token, user_params) do
      {:ok, {_user, _expired_tokens}} ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           gettext("Contraseña restablecida correctamente. Ya puedes iniciar sesión.")
         )
         |> push_navigate(to: ~p"/users/log-in")}

      {:error, :invalid_token} ->
        {:noreply,
         socket
         |> put_flash(:error, gettext("El enlace de recuperación es inválido o ha caducado."))
         |> push_navigate(to: ~p"/users/log-in")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign_form(socket, changeset)}
    end
  end

  def handle_event("validate", %{"user" => user_params}, socket) do
    user = Accounts.get_user_by_reset_password_token(socket.assigns.token)

    changeset =
      user
      |> Accounts.change_user_password(user_params, hash_password: false)
      |> Map.put(:action, :validate)

    {:noreply, assign_form(socket, changeset)}
  end

  defp assign_form(socket, %Ecto.Changeset{} = changeset) do
    assign(socket, form: to_form(changeset, as: "user"))
  end
end
