defmodule QuienEsMiAmigoInvisibleWeb.GoogleOAuth.TestProvider do
  @moduledoc """
  Provider falso para tests del flujo Google OAuth.

  El `code` codifica el resultado:
    * `"ok:<email>:<name>"` → verificación correcta
    * cualquier otra cosa → `{:error, :invalid}`
  """

  @behaviour QuienEsMiAmigoInvisibleWeb.GoogleOAuthProvider

  def configured?, do: true

  def authorize_url(state, redirect_uri) do
    "https://accounts.google.test/o/oauth2/v2/auth?state=#{state}&redirect_uri=#{URI.encode_www_form(redirect_uri)}&response_type=code&client_id=test-client-id"
  end

  def exchange_and_verify("ok:" <> identity, _redirect_uri) do
    [email, name] = String.split(identity, ":", parts: 2)
    {:ok, %{email: email, name: name, sub: "google-sub-#{System.unique_integer()}"}}
  end

  def exchange_and_verify(_code, _redirect_uri), do: {:error, :invalid}
end
