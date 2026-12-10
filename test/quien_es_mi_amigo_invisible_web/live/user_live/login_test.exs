defmodule QuienEsMiAmigoInvisibleWeb.UserLive.LoginTest do
  use QuienEsMiAmigoInvisibleWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import QuienEsMiAmigoInvisible.AccountsFixtures

  describe "login page" do
    test "renders login page", %{conn: conn} do
      {:ok, _lv, html} = live(conn, ~p"/users/log-in")

      assert html =~ "Iniciar sesión"
      assert html =~ "Regístrate"
      assert html =~ "He olvidado mi contraseña"
      assert html =~ "Continuar con Google"
    end
  end

  describe "user login - password" do
    test "redirects if user logs in with valid credentials", %{conn: conn} do
      user = user_fixture()

      {:ok, lv, _html} = live(conn, ~p"/users/log-in")

      form =
        form(lv, "#login-form",
          user: %{email: user.email, password: valid_user_password(), remember_me: true}
        )

      conn = submit_form(form, conn)

      assert redirected_to(conn) == ~p"/"
    end

    test "redirects to login page with a flash error if credentials are invalid", %{
      conn: conn
    } do
      {:ok, lv, _html} = live(conn, ~p"/users/log-in")

      form =
        form(lv, "#login-form", user: %{"email" => "test@email.com", "password" => "123456"})

      conn = submit_form(form, conn)

      assert Phoenix.Flash.get(conn.assigns.flash, :error) == "Email o contraseña incorrectos"
      assert redirected_to(conn) == ~p"/users/log-in"
    end

    test "shows a specific flash when the account is not confirmed", %{conn: conn} do
      user = unconfirmed_user_fixture()

      {:ok, lv, _html} = live(conn, ~p"/users/log-in")

      form =
        form(lv, "#login-form",
          user: %{"email" => user.email, "password" => valid_user_password()}
        )

      conn = submit_form(form, conn)

      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "aún no está confirmada"
      assert redirected_to(conn) == ~p"/users/log-in"
      refute get_session(conn, :user_token)
    end
  end

  describe "login navigation" do
    test "redirects to registration page when the register link is clicked", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/log-in")

      {:ok, _login_live, login_html} =
        lv
        |> element("main a", "Regístrate")
        |> render_click()
        |> follow_redirect(conn, ~p"/users/register")

      assert login_html =~ "Crear una cuenta"
    end
  end

  describe "re-authentication (sudo mode)" do
    setup %{conn: conn} do
      user = user_fixture()
      %{user: user, conn: log_in_user(conn, user)}
    end

    test "shows login page with email filled in", %{conn: conn, user: user} do
      {:ok, _lv, html} = live(conn, ~p"/users/log-in")

      assert html =~ "Debes volver a autenticarte"
      refute html =~ "¿No tienes cuenta?"

      assert html =~
               ~s(<input type="email" name="user[email]" id="user_email" value="#{user.email}")
    end
  end
end
