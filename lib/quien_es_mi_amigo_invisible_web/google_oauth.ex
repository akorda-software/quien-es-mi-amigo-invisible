defmodule QuienEsMiAmigoInvisibleWeb.GoogleOAuth do
  @moduledoc """
  Integración con Google OAuth 2.0 usando `Req` como cliente HTTP.

  Flujo (Authorization Code):
    1. `authorize_url/2` construye la URL de consentimiento con `state`
       anti-CSRF generado por el controlador.
    2. `exchange_and_verify/2` canjea el `code` por un `id_token` y lo
       verifica contra el endpoint `tokeninfo` de Google (firma y
       caducidad validadas por Google), comprobando además `aud`,
       `email_verified` y `exp`.
    3. Solo se acepta un email verificado por Google.

  ## Configuración

  Se lee en tiempo de ejecución (runtime), sin reiniciar en releases:

      # variables de entorno
      GOOGLE_CLIENT_ID=...
      GOOGLE_CLIENT_SECRET=...

      # o application env (tiene prioridad)
      config :quien_es_mi_amigo_invisible, :google_oauth,
        client_id: "...",
        client_secret: "..."

  El redirect URI registrado en Google debe ser
  `https://<tu-dominio>/auth/google/callback` (el valor que genera la
  app). Se puede sobrescribir con la variable de entorno
  `GOOGLE_REDIRECT_URI` (config `:redirect_uri`), que el controlador
  aplica por igual al iniciar el flujo y al canjear el código.
  """

  @authorize_url "https://accounts.google.com/o/oauth2/v2/auth"
  @token_url "https://oauth2.googleapis.com/token"
  @tokeninfo_url "https://oauth2.googleapis.com/tokeninfo"
  @scope "openid email profile"

  @req_options [receive_timeout: 10_000, retry: :safe_transient, max_retries: 2]

  def config do
    app_env = Application.get_env(:quien_es_mi_amigo_invisible, :google_oauth, [])

    %{
      client_id: app_env[:client_id] || System.get_env("GOOGLE_CLIENT_ID"),
      client_secret: app_env[:client_secret] || System.get_env("GOOGLE_CLIENT_SECRET")
    }
  end

  def configured? do
    config().client_id not in [nil, ""] and config().client_secret not in [nil, ""]
  end

  @doc """
  Construye la URL de autorización de Google.

  `state` es un valor aleatorio generado por el controlador que se
  almacena en la sesión y se compara (comparación constante) en el
  callback para prevenir CSRF.
  """
  def authorize_url(state, redirect_uri) when is_binary(state) and is_binary(redirect_uri) do
    query =
      URI.encode_query(%{
        "client_id" => config().client_id,
        "redirect_uri" => redirect_uri,
        "response_type" => "code",
        "scope" => @scope,
        "state" => state,
        "prompt" => "select_account"
      })

    "#{@authorize_url}?#{query}"
  end

  @doc """
  Canjea el código de autorización y verifica el `id_token` resultante.

  Devuelve `{:ok, %{email: ..., name: ...}}` solo si Google certifica
  el email como verificado, el token es para nuestro `client_id` y no
  ha caducado.
  """
  def exchange_and_verify(code, redirect_uri) when is_binary(code) do
    with {:ok, id_token} <- exchange_code(code, redirect_uri),
         {:ok, claims} <- fetch_id_token_claims(id_token) do
      validate_id_token_claims(claims, config().client_id, System.system_time(:second))
    end
  end

  defp exchange_code(code, redirect_uri) do
    cfg = config()

    request = fn ->
      opts =
        Keyword.put(@req_options, :form, %{
          client_id: cfg.client_id,
          client_secret: cfg.client_secret,
          code: code,
          grant_type: "authorization_code",
          redirect_uri: redirect_uri
        })

      Req.post(@token_url, opts)
    end

    case safe(request) do
      {:ok, %Req.Response{status: 200, body: %{"id_token" => id_token}}}
      when is_binary(id_token) ->
        {:ok, id_token}

      _ ->
        {:error, :code_exchange_failed}
    end
  end

  defp fetch_id_token_claims(id_token) do
    opts = Keyword.put(@req_options, :params, id_token: id_token)

    case safe(fn -> Req.get(@tokeninfo_url, opts) end) do
      {:ok, %Req.Response{status: 200, body: claims}} when is_map(claims) ->
        {:ok, claims}

      _ ->
        {:error, :invalid_id_token}
    end
  end

  @doc """
  Valida los claims de un `id_token` de Google.

  Función pura (testeable): comprueba que el `client_id` esté
  configurado, el emisor sea Google, la audiencia, el email verificado,
  la presencia de email y `sub`, y la caducidad. Devuelve la identidad
  normalizada.
  """
  @google_issuers ["https://accounts.google.com", "accounts.google.com"]

  def validate_id_token_claims(claims, client_id, now) when is_map(claims) do
    verified? = claims["email_verified"] in [true, "true", "True"]
    exp = to_integer(claims["exp"])
    iss = claims["iss"]
    aud = claims["aud"]
    sub = claims["sub"]
    email = claims["email"]

    cond do
      not (is_binary(client_id) and client_id != "") ->
        {:error, :invalid_client_id}

      iss not in @google_issuers ->
        {:error, :wrong_issuer}

      aud != client_id ->
        {:error, :wrong_audience}

      not verified? ->
        {:error, :email_not_verified}

      not (is_binary(email) and email != "") ->
        {:error, :missing_email}

      not (is_binary(sub) and sub != "") ->
        {:error, :missing_sub}

      not (is_integer(exp) and exp > now) ->
        {:error, :expired_token}

      true ->
        {:ok, %{email: email, name: claims["name"], sub: sub}}
    end
  end

  # Parse estricto: el valor debe ser un entero o un binario que
  # represente exactamente un entero (sin basura al final). Cualquier
  # otra cosa es un `exp` malformado y se trata como token inválido.
  defp to_integer(value) when is_integer(value), do: value

  defp to_integer(value) when is_binary(value) do
    case Integer.parse(value) do
      {int, ""} -> int
      _ -> nil
    end
  end

  defp to_integer(_), do: nil

  defp safe(request) do
    request.()
  rescue
    _ -> {:error, :request_failed}
  catch
    _, _ -> {:error, :request_failed}
  end
end
