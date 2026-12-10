defmodule QuienEsMiAmigoInvisibleWeb.GoogleAuthController do
  use QuienEsMiAmigoInvisibleWeb, :controller

  alias QuienEsMiAmigoInvisible.Accounts
  alias QuienEsMiAmigoInvisibleWeb.GoogleOAuth
  alias QuienEsMiAmigoInvisibleWeb.Locale
  alias QuienEsMiAmigoInvisibleWeb.UserAuth

  @doc """
  Redirige a la pantalla de consentimiento de Google.

  Genera un `state` aleatorio que se guarda en la sesión y se verifica
  en el callback (protección CSRF).
  """
  def request(conn, _params) do
    provider = provider()

    if provider.configured?() do
      state = Base.url_encode64(:crypto.strong_rand_bytes(24), padding: false)
      redirect_uri = redirect_uri(conn)

      conn
      |> put_session(:google_oauth_state, state)
      |> redirect(external: provider.authorize_url(state, redirect_uri))
    else
      conn
      |> put_flash(:error, gettext("El acceso con Google aún no está configurado."))
      |> redirect(to: ~p"/users/log-in")
    end
  end

  @doc """
  Callback de Google: valida state, canjea el código y entra/vincula la cuenta.
  """
  def callback(conn, %{"state" => state, "code" => code}) do
    redirect_uri = redirect_uri(conn)

    with true <- valid_state?(conn, state),
         {:ok, identity} <- provider().exchange_and_verify(code, redirect_uri),
         {:ok, user} <- Accounts.upsert_google_user(identity, locale: conn.assigns.locale) do
      conn
      |> delete_session(:google_oauth_state)
      |> put_flash(:info, gettext("Sesión iniciada correctamente."))
      |> UserAuth.log_in_user(user, %{"remember_me" => "true"})
    else
      _ ->
        conn
        |> delete_session(:google_oauth_state)
        |> put_flash(
          :error,
          gettext("No se pudo completar el acceso con Google. Inténtalo de nuevo.")
        )
        |> redirect(to: ~p"/users/log-in")
    end
  end

  def callback(conn, _params) do
    conn
    |> delete_session(:google_oauth_state)
    |> put_flash(
      :error,
      gettext("No se pudo completar el acceso con Google. Inténtalo de nuevo.")
    )
    |> redirect(to: ~p"/users/log-in")
  end

  defp valid_state?(conn, state) do
    expected = get_session(conn, :google_oauth_state)

    is_binary(expected) and is_binary(state) and
      Plug.Crypto.secure_compare(expected, state)
  end

  # Redirect URI usado tanto al iniciar el flujo como al canjear el
  # código (debe coincidir exactamente con el registrado en Google).
  # Por defecto es la del dominio de la petición; se puede sobrescribir con la
  # variable de entorno GOOGLE_REDIRECT_URI (config `:google_oauth` →
  # `:redirect_uri`, ver runtime.exs y .env.example).
  defp redirect_uri(conn) do
    configured =
      Application.get_env(:quien_es_mi_amigo_invisible, :google_oauth, [])
      |> Keyword.get(:redirect_uri)

    case {configured, conn.assigns[:locale]} do
      {uri, _locale} when is_binary(uri) and uri != "" ->
        uri

      # En el dominio de la petición (español o inglés): Google devuelve al
      # usuario allí, donde está su sesión con el `state`. Con la URL fija
      # del endpoint, desde el dominio inglés volvía al español y fallaba.
      {_uri, locale} when is_binary(locale) ->
        Locale.url_for(locale, ~p"/auth/google/callback")

      _ ->
        url(conn, ~p"/auth/google/callback")
    end
  end

  defp provider do
    Application.get_env(:quien_es_mi_amigo_invisible, :google_oauth_provider, GoogleOAuth)
  end
end
