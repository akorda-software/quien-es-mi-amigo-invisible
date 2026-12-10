defmodule QuienEsMiAmigoInvisibleWeb.UserLive.RegistrationTest do
  use QuienEsMiAmigoInvisibleWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import QuienEsMiAmigoInvisible.AccountsFixtures

  describe "Registration page" do
    test "renders registration page", %{conn: conn} do
      {:ok, _lv, html} = live(conn, ~p"/users/register")

      assert html =~ "Crear una cuenta"
      assert html =~ "Inicia sesión"
      assert html =~ "Continuar con Google"
    end

    test "redirects if already logged in", %{conn: conn} do
      result =
        conn
        |> log_in_user(user_fixture())
        |> live(~p"/users/register")
        |> follow_redirect(conn, ~p"/")

      assert {:ok, _conn} = result
    end

    test "renders errors for invalid data", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/register")

      result =
        lv
        |> element("#registration-form")
        |> render_change(user: %{"email" => "with spaces"})

      assert result =~ "no parece un email válido"
    end
  end

  describe "register user" do
    test "creates account and sends confirmation email but does not log in", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/register")

      email = unique_user_email()

      form =
        form(lv, "#registration-form",
          user:
            valid_user_attributes(
              email: email,
              password: valid_user_password(),
              password_confirmation: valid_user_password()
            )
        )

      {:ok, _lv, html} =
        render_submit(form)
        |> follow_redirect(conn, ~p"/users/log-in")

      assert html =~ ~r/Hemos enviado un email a .* para confirmar tu cuenta/

      user = QuienEsMiAmigoInvisible.Accounts.get_user_by_email(email)
      assert user
      assert user.name
      refute user.confirmed_at

      assert QuienEsMiAmigoInvisible.Repo.get_by!(QuienEsMiAmigoInvisible.Accounts.UserToken,
               user_id: user.id
             ).context == "confirm"
    end

    test "renders errors for duplicated email", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/register")

      user = user_fixture(%{email: "test@email.com"})

      result =
        lv
        |> form("#registration-form",
          user: %{"email" => user.email, "password" => valid_user_password()}
        )
        |> render_submit()

      assert result =~ "ya tiene una cuenta asociada"
    end

    test "renders errors for short password", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/register")

      result =
        lv
        |> form("#registration-form",
          user: valid_user_attributes(password: "corta1")
        )
        |> render_submit()

      assert result =~ "debe tener entre 8 y 72 caracteres"
    end
  end

  describe "registration navigation" do
    test "renders errors when the password confirmation does not match", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/register")

      result =
        lv
        |> form("#registration-form",
          user:
            valid_user_attributes(
              password: valid_user_password(),
              password_confirmation: "otra contraseña 9"
            )
        )
        |> render_submit()

      assert result =~ "no coincide con la contraseña"
    end

    test "renders errors for a password without letters or numbers", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/register")

      result =
        lv
        |> form("#registration-form",
          user: valid_user_attributes(password: "12345678", password_confirmation: "12345678")
        )
        |> render_submit()

      assert result =~ "debe incluir al menos una letra"

      result =
        lv
        |> form("#registration-form",
          user:
            valid_user_attributes(password: "solo letras", password_confirmation: "solo letras")
        )
        |> render_submit()

      assert result =~ "debe incluir al menos un número"
    end

    test "redirects to login page when the login link is clicked", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/register")

      {:ok, _login_live, login_html} =
        lv
        |> element("main a", "Inicia sesión")
        |> render_click()
        |> follow_redirect(conn, ~p"/users/log-in")

      assert login_html =~ "Iniciar sesión"
    end
  end
end
