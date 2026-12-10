defmodule QuienEsMiAmigoInvisibleWeb.UserLive.ForgotPasswordTest do
  use QuienEsMiAmigoInvisibleWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import QuienEsMiAmigoInvisible.AccountsFixtures
  alias QuienEsMiAmigoInvisible.Accounts
  alias QuienEsMiAmigoInvisible.Repo

  describe "forgot password page" do
    test "renders the page", %{conn: conn} do
      {:ok, _lv, html} = live(conn, ~p"/users/reset-password")

      assert html =~ "Recuperar contraseña"
    end
  end

  describe "reset password" do
    @tag :capture_log
    test "sends reset token to the registered user", %{conn: conn} do
      user = user_fixture()

      {:ok, lv, _html} = live(conn, ~p"/users/reset-password")

      {:ok, _lv, html} =
        lv
        |> form("#reset-password-form", user: %{"email" => user.email})
        |> render_submit()
        |> follow_redirect(conn, ~p"/users/log-in")

      assert html =~ "Si tu email está registrado"

      assert Repo.get_by(Accounts.UserToken, user_id: user.id).context == "reset_password"
    end

    test "does not send reset token if email is not registered", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/reset-password")

      {:ok, _lv, html} =
        lv
        |> form("#reset-password-form", user: %{"email" => "idonotexist@example.com"})
        |> render_submit()
        |> follow_redirect(conn, ~p"/users/log-in")

      assert html =~ "Si tu email está registrado"
      refute Repo.get_by(Accounts.UserToken, context: "reset_password")
    end
  end
end
