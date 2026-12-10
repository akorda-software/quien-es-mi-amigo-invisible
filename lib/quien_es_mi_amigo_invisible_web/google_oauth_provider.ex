defmodule QuienEsMiAmigoInvisibleWeb.GoogleOAuthProvider do
  @moduledoc """
  Contrato del proveedor de Google OAuth.

  La implementación por defecto es `QuienEsMiAmigoInvisibleWeb.GoogleOAuth`
  (HTTP real con `Req`). En tests se puede sustituir mediante

      Application.put_env(:quien_es_mi_amigo_invisible, :google_oauth_provider, MyProvider)

  siempre que `MyProvider` implemente este comportamiento.
  """

  @callback configured?() :: boolean()

  @callback authorize_url(state :: String.t(), redirect_uri :: String.t()) :: String.t()

  @callback exchange_and_verify(code :: String.t(), redirect_uri :: String.t()) ::
              {:ok, %{email: String.t(), name: term(), sub: term()}} | {:error, atom()}
end
