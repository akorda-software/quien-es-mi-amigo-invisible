defmodule QuienEsMiAmigoInvisibleWeb.LocaleController do
  @moduledoc """
  Cambio de idioma entre dominios (ES ↔ EN) conservando la ruta y, si la
  hay, la sesión iniciada.

  Las cookies de sesión son por dominio, así que al saltar de
  `amigoinvisible.akorda.es` a `secretsanta.akorda.es` (o
  al revés) la sesión no viaja sola. El flujo:

      GET /locale/switch?to=en&redirect=/groups/abc   (dominio actual)
        │  (usuario con sesión: firma un token corto con Phoenix.Token)
        ▼
      302 https://secretsanta.akorda.es/locale/handoff?token=…&redirect=/groups/abc
        │  (verifica el token, crea ahí una sesión nueva)
        ▼
      302 /groups/abc  (logueado en el otro dominio, misma ruta)

  Sin sesión el salto es directo a la misma ruta en el otro dominio.

  Seguridad del handoff: el token es un `Phoenix.Token` firmado con el
  `secret_key_base` (compartido: es la misma app) con `max_age` de 120s
  — vive menos que el propio redirect — y solo autoriza "iniciar sesión
  como su firmante" una vez en la ventana. Cerrar sesión en un dominio
  no cierra el otro: cada dominio mantiene su propia cookie.
  """

  use QuienEsMiAmigoInvisibleWeb, :controller

  alias QuienEsMiAmigoInvisible.Accounts
  alias QuienEsMiAmigoInvisibleWeb.{Locale, UserAuth}

  @handoff_salt "locale handoff"
  @handoff_max_age 120

  @doc """
  Redirige a la misma ruta en el dominio del idioma pedido. Con sesión
  iniciada pasa por el handoff firmado para arrastrarla al otro dominio.
  """
  def switch(conn, %{"to" => to} = params) do
    with locale when locale in ["es", "en"] <- to,
         path = safe_path(params["redirect"] || "/"),
         true <- locale != conn.assigns.locale do
      conn
      |> maybe_handoff(locale, path)
      |> halt()
    else
      _ ->
        conn
        |> redirect(to: safe_path(params["redirect"] || "/"))
        |> halt()
    end
  end

  def switch(conn, params) do
    redirect(conn, to: safe_path(params["redirect"] || "/"))
  end

  defp maybe_handoff(conn, locale, path) do
    user = conn.assigns.current_scope && conn.assigns.current_scope.user

    url =
      if user do
        token =
          Phoenix.Token.sign(
            QuienEsMiAmigoInvisibleWeb.Endpoint,
            @handoff_salt,
            user.id,
            max_age: @handoff_max_age
          )

        Locale.url_for(locale, "/locale/handoff?token=#{token}&redirect=#{URI.encode(path)}")
      else
        Locale.url_for(locale, path)
      end

    redirect(conn, external: url)
  end

  @doc """
  Recibe el handoff en el dominio de destino: valida el token, crea la
  sesión local y deja al usuario en la ruta original.
  """
  def handoff(conn, %{"token" => token} = params) do
    path = safe_path(params["redirect"] || "/")

    with {:ok, user_id} <-
           Phoenix.Token.verify(QuienEsMiAmigoInvisibleWeb.Endpoint, @handoff_salt, token,
             max_age: @handoff_max_age
           ),
         {:ok, user} <- fetch_user(user_id) do
      conn
      |> put_session(:user_return_to, path)
      |> UserAuth.log_in_user(user, %{})
    else
      _ ->
        conn
        |> put_flash(:error, gettext("El enlace para cambiar de idioma ha expirado."))
        |> redirect(to: path)
    end
  end

  def handoff(conn, params) do
    redirect(conn, to: safe_path(params["redirect"] || "/"))
  end

  defp fetch_user(id) do
    {:ok, Accounts.get_user!(id)}
  rescue
    Ecto.NoResultsError -> :error
  end

  # Solo rutas locales: "/"…, nunca "//host", "https://…" ni "javascript:…"
  defp safe_path(path) when is_binary(path) do
    if String.starts_with?(path, "/") and not String.starts_with?(path, "//") do
      path
    else
      "/"
    end
  end

  defp safe_path(_), do: "/"
end
