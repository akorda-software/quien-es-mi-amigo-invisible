defmodule QuienEsMiAmigoInvisibleWeb.UserConfirmationController do
  use QuienEsMiAmigoInvisibleWeb, :controller

  alias QuienEsMiAmigoInvisible.Accounts

  @doc """
  Confirma la cuenta con el token recibido por email.
  """
  def confirm(conn, %{"token" => token}) do
    case Accounts.confirm_user(token) do
      {:ok, _user} ->
        conn
        |> put_flash(:info, gettext("Cuenta confirmada correctamente. Ya puedes iniciar sesión."))
        |> redirect(to: ~p"/users/log-in")

      {:error, :already_confirmed} ->
        conn
        |> put_flash(:info, gettext("Tu cuenta ya estaba confirmada. Ya puedes iniciar sesión."))
        |> redirect(to: ~p"/users/log-in")

      {:error, :invalid_token} ->
        conn
        |> put_flash(:error, gettext("El enlace de confirmación es inválido o ha caducado."))
        |> redirect(to: ~p"/users/log-in")
    end
  end
end
