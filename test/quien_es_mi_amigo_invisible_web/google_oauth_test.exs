defmodule QuienEsMiAmigoInvisibleWeb.GoogleOAuthTest do
  # Cambia la configuración global de :google_oauth: no puede ser async.
  use QuienEsMiAmigoInvisible.DataCase, async: false

  alias QuienEsMiAmigoInvisibleWeb.GoogleOAuth

  describe "validate_id_token_claims/3" do
    @client_id "mi-client-id"
    @now 1_800_000_000

    defp claims(overrides \\ %{}) do
      Map.merge(
        %{
          "aud" => @client_id,
          "iss" => "https://accounts.google.com",
          "sub" => "1234567890",
          "email" => "ana@example.com",
          "email_verified" => "true",
          "exp" => Integer.to_string(@now + 600),
          "name" => "Ana"
        },
        overrides
      )
    end

    test "accepts a valid verified token" do
      assert {:ok, %{email: "ana@example.com", name: "Ana"}} =
               GoogleOAuth.validate_id_token_claims(claims(), @client_id, @now)
    end

    test "accepts boolean email_verified" do
      assert {:ok, _} =
               GoogleOAuth.validate_id_token_claims(
                 claims(%{"email_verified" => true, "exp" => @now + 600}),
                 @client_id,
                 @now
               )
    end

    test "rejects a different audience" do
      assert {:error, :wrong_audience} =
               GoogleOAuth.validate_id_token_claims(claims(), "otro-client-id", @now)
    end

    test "rejects a non verified email" do
      assert {:error, :email_not_verified} =
               GoogleOAuth.validate_id_token_claims(
                 claims(%{"email_verified" => "false"}),
                 @client_id,
                 @now
               )
    end

    test "rejects a missing email" do
      assert {:error, :missing_email} =
               GoogleOAuth.validate_id_token_claims(
                 claims(%{"email" => nil}),
                 @client_id,
                 @now
               )
    end

    test "rejects an expired token" do
      assert {:error, :expired_token} =
               GoogleOAuth.validate_id_token_claims(
                 claims(%{"exp" => Integer.to_string(@now - 1)}),
                 @client_id,
                 @now
               )
    end

    test "rejects a malformed exp without crashing" do
      assert {:error, :expired_token} =
               GoogleOAuth.validate_id_token_claims(
                 claims(%{"exp" => "no-es-un-numero"}),
                 @client_id,
                 @now
               )
    end

    test "rejects an exp with trailing garbage" do
      assert {:error, :expired_token} =
               GoogleOAuth.validate_id_token_claims(
                 claims(%{"exp" => "#{@now + 600}abc"}),
                 @client_id,
                 @now
               )
    end

    test "rejects an unconfigured client_id even if aud matches" do
      assert {:error, :invalid_client_id} =
               GoogleOAuth.validate_id_token_claims(
                 claims(%{"aud" => nil}),
                 nil,
                 @now
               )
    end

    test "rejects a wrong or missing issuer" do
      assert {:error, :wrong_issuer} =
               GoogleOAuth.validate_id_token_claims(
                 claims(%{"iss" => "https://evil.example.com"}),
                 @client_id,
                 @now
               )

      assert {:error, :wrong_issuer} =
               GoogleOAuth.validate_id_token_claims(
                 claims(%{"iss" => nil}),
                 @client_id,
                 @now
               )
    end

    test "rejects a missing sub" do
      assert {:error, :missing_sub} =
               GoogleOAuth.validate_id_token_claims(
                 claims(%{"sub" => nil}),
                 @client_id,
                 @now
               )
    end
  end

  describe "authorize_url/2" do
    test "includes state, redirect_uri and the oauth params" do
      Application.put_env(:quien_es_mi_amigo_invisible, :google_oauth,
        client_id: "client-id-test",
        client_secret: "secret-test"
      )

      url = GoogleOAuth.authorize_url("mi-estado", "http://localhost:4080/auth/google/callback")
      assert String.starts_with?(url, "https://accounts.google.com/o/oauth2/v2/auth?")

      query = URI.new!(url) |> Map.fetch!(:query) |> URI.decode_query()

      assert query["state"] == "mi-estado"
      assert query["redirect_uri"] == "http://localhost:4080/auth/google/callback"
      assert query["response_type"] == "code"
      assert query["client_id"] == "client-id-test"
      assert query["scope"] == "openid email profile"

      assert GoogleOAuth.configured?()
    after
      Application.delete_env(:quien_es_mi_amigo_invisible, :google_oauth)
    end
  end
end
