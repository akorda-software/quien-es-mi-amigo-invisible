defmodule QuienEsMiAmigoInvisibleWeb.GoogleAuthControllerTest do
  # Cambia la configuración global de :google_oauth: no puede ser async.
  use QuienEsMiAmigoInvisibleWeb.ConnCase, async: false

  import QuienEsMiAmigoInvisible.AccountsFixtures
  alias QuienEsMiAmigoInvisible.Accounts

  setup %{conn: conn} do
    Application.put_env(
      :quien_es_mi_amigo_invisible,
      :google_oauth_provider,
      QuienEsMiAmigoInvisibleWeb.GoogleOAuth.TestProvider
    )

    on_exit(fn ->
      Application.delete_env(:quien_es_mi_amigo_invisible, :google_oauth_provider)
    end)

    %{conn: init_test_session(conn, %{})}
  end

  describe "GET /auth/google" do
    test "redirects to Google storing a state in the session", %{conn: conn} do
      conn = get(conn, ~p"/auth/google")

      assert redirected_to(conn) =~ "accounts.google.test"

      assert %{"state" => state} =
               conn |> redirected_to() |> URI.new!() |> Map.fetch!(:query) |> URI.decode_query()

      assert byte_size(state) > 10
      assert get_session(conn, :google_oauth_state) == state
    end

    test "returns to the domain where the login started (es / en)", %{conn: conn} do
      redirect_uri = fn host ->
        %{conn | host: host}
        |> get(~p"/auth/google")
        |> redirected_to()
        |> URI.new!()
        |> Map.fetch!(:query)
        |> URI.decode_query()
        |> Map.fetch!("redirect_uri")
      end

      assert %URI{host: "localhost", path: "/auth/google/callback"} =
               URI.parse(redirect_uri.("localhost"))

      assert %URI{host: "en.localhost", path: "/auth/google/callback"} =
               URI.parse(redirect_uri.("en.localhost"))
    end

    test "shows a friendly error when Google is not configured", %{conn: conn} do
      Application.put_env(
        :quien_es_mi_amigo_invisible,
        :google_oauth_provider,
        NotConfiguredProvider
      )

      conn = get(conn, ~p"/auth/google")

      assert redirected_to(conn) == ~p"/users/log-in"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "no está configurado"
    end
  end

  describe "GET /auth/google/callback" do
    test "creates a confirmed account and logs the user in", %{conn: conn} do
      email = unique_user_email()

      conn =
        conn
        |> put_session(:google_oauth_state, "estado-valido")
        |> get(~p"/auth/google/callback", %{
          "state" => "estado-valido",
          "code" => "ok:#{email}:Ana Google"
        })

      assert get_session(conn, :user_token)
      assert redirected_to(conn) == ~p"/"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Sesión iniciada"

      user = Accounts.get_user_by_email(email)
      assert user.name == "Ana Google"
      assert user.confirmed_at
      assert is_nil(user.hashed_password)
    end

    test "links by normalized email when the account already exists", %{conn: conn} do
      user = user_fixture()

      conn =
        conn
        |> put_session(:google_oauth_state, "estado-valido")
        |> get(~p"/auth/google/callback", %{
          "state" => "estado-valido",
          "code" => "ok: #{String.upcase(user.email)} :Otro Nombre"
        })

      assert get_session(conn, :user_token)

      # misma cuenta, sin duplicar
      assert Accounts.get_user_by_email(user.email).id == user.id

      # el nombre visible de la cuenta existente no cambia
      assert Accounts.get_user!(user.id).name == user.name
    end

    test "rejects the callback when the state does not match", %{conn: conn} do
      conn =
        conn
        |> put_session(:google_oauth_state, "estado-valido")
        |> get(~p"/auth/google/callback", %{
          "state" => "estado-maligno",
          "code" => "ok:#{unique_user_email()}:Nombre"
        })

      refute get_session(conn, :user_token)
      assert redirected_to(conn) == ~p"/users/log-in"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "No se pudo completar"
    end

    test "rejects the callback when there is no session state", %{conn: conn} do
      conn =
        get(conn, ~p"/auth/google/callback", %{
          "state" => "estado-maligno",
          "code" => "ok:#{unique_user_email()}:Nombre"
        })

      refute get_session(conn, :user_token)
      assert redirected_to(conn) == ~p"/users/log-in"
    end

    test "rejects the callback without crashing when the state is not a binary", %{conn: conn} do
      conn =
        conn
        |> put_session(:google_oauth_state, "estado-valido")
        |> get(~p"/auth/google/callback", %{
          "state" => %{"spoof" => "1"},
          "code" => "ok:#{unique_user_email()}:Nombre"
        })

      refute get_session(conn, :user_token)
      assert redirected_to(conn) == ~p"/users/log-in"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "No se pudo completar"
    end

    test "rejects the callback when Google returns an error", %{conn: conn} do
      conn =
        conn
        |> put_session(:google_oauth_state, "estado-valido")
        |> get(~p"/auth/google/callback", %{
          "state" => "estado-valido",
          "error" => "access_denied"
        })

      refute get_session(conn, :user_token)
      assert redirected_to(conn) == ~p"/users/log-in"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "No se pudo completar"
    end

    test "rejects the callback when token verification fails", %{conn: conn} do
      conn =
        conn
        |> put_session(:google_oauth_state, "estado-valido")
        |> get(~p"/auth/google/callback", %{
          "state" => "estado-valido",
          "code" => "codigo-malo"
        })

      refute get_session(conn, :user_token)
      assert redirected_to(conn) == ~p"/users/log-in"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "No se pudo completar"
    end
  end

  describe "GET /auth/google with a configured redirect URI" do
    @configured_redirect_uri "https://oauth.example.com/auth/google/callback"

    setup do
      Application.put_env(:quien_es_mi_amigo_invisible, :google_oauth,
        redirect_uri: @configured_redirect_uri
      )

      on_exit(fn ->
        Application.delete_env(:quien_es_mi_amigo_invisible, :google_oauth)
      end)

      :ok
    end

    test "uses the configured redirect URI in the authorize URL", %{conn: conn} do
      conn = get(conn, ~p"/auth/google")

      query = conn |> redirected_to() |> URI.new!() |> Map.fetch!(:query) |> URI.decode_query()

      assert query["redirect_uri"] == @configured_redirect_uri
    end

    test "uses the configured redirect URI when exchanging the code", %{conn: conn} do
      Application.put_env(
        :quien_es_mi_amigo_invisible,
        :google_oauth_provider,
        RedirectCheckingProvider
      )

      conn =
        conn
        |> put_session(:google_oauth_state, "estado-valido")
        |> get(~p"/auth/google/callback", %{
          "state" => "estado-valido",
          "code" => "cualquiera"
        })

      assert get_session(conn, :user_token)
      assert Accounts.get_user_by_email("redirect-uri-check@example.com")
    end
  end
end

defmodule NotConfiguredProvider do
  @behaviour QuienEsMiAmigoInvisibleWeb.GoogleOAuthProvider

  def configured?, do: false
  def authorize_url(_state, _redirect_uri), do: ""
  def exchange_and_verify(_code, _redirect_uri), do: {:error, :not_configured}
end

defmodule RedirectCheckingProvider do
  @behaviour QuienEsMiAmigoInvisibleWeb.GoogleOAuthProvider

  def configured?, do: true

  def authorize_url(_state, _redirect_uri), do: "https://accounts.google.test/auth"

  # Solo acepta el redirect URI configurado: si el callback no lo usa,
  # el canje falla y no se inicia sesión.
  def exchange_and_verify(_code, "https://oauth.example.com/auth/google/callback") do
    {:ok, %{email: "redirect-uri-check@example.com", name: "Redirect", sub: "sub-redirect"}}
  end

  def exchange_and_verify(_code, _other_redirect_uri), do: {:error, :bad_redirect_uri}
end
