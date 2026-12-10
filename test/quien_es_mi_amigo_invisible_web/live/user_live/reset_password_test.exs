defmodule QuienEsMiAmigoInvisibleWeb.UserLive.ResetPasswordTest do
  use QuienEsMiAmigoInvisibleWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import QuienEsMiAmigoInvisible.AccountsFixtures
  alias QuienEsMiAmigoInvisible.Accounts

  describe "reset password page" do
    test "renders the page with a valid token", %{conn: conn} do
      user = user_fixture()

      token =
        extract_user_token(fn url ->
          Accounts.deliver_user_reset_password_instructions(user, url)
        end)

      {:ok, _lv, html} = live(conn, ~p"/users/reset-password/#{token}")

      assert html =~ "Restablecer contraseña"
    end

    test "redirects with an invalid token", %{conn: conn} do
      {:error, redirect} = live(conn, ~p"/users/reset-password/oops")

      assert {:live_redirect, %{to: path, flash: flash}} = redirect
      assert path == ~p"/users/log-in"
      assert %{"error" => message} = flash
      assert message =~ "inválido o ha caducado"
    end
  end

  describe "reset password form" do
    setup %{conn: conn} do
      user = user_fixture()

      token =
        extract_user_token(fn url ->
          Accounts.deliver_user_reset_password_instructions(user, url)
        end)

      %{conn: conn, user: user, token: token}
    end

    test "resets the password and redirects to login", %{conn: conn, user: user, token: token} do
      new_password = "nueva contraseña valida 1!"

      {:ok, lv, _html} = live(conn, ~p"/users/reset-password/#{token}")

      {:ok, _lv, html} =
        lv
        |> form("#reset-password-form",
          user: %{"password" => new_password, "password_confirmation" => new_password}
        )
        |> render_submit()
        |> follow_redirect(conn, ~p"/users/log-in")

      assert html =~ "Contraseña restablecida correctamente"
      assert Accounts.get_user_by_email_and_password(user.email, new_password)
    end

    test "renders errors for mismatching passwords", %{conn: conn, token: token} do
      {:ok, lv, _html} = live(conn, ~p"/users/reset-password/#{token}")

      result =
        lv
        |> form("#reset-password-form",
          user: %{"password" => "la nueva contraseña", "password_confirmation" => "otra"}
        )
        |> render_submit()

      assert result =~ "no coincide con la contraseña"
    end

    test "renders errors for a short password", %{conn: conn, token: token} do
      {:ok, lv, _html} = live(conn, ~p"/users/reset-password/#{token}")

      result =
        lv
        |> form("#reset-password-form",
          user: %{"password" => "corta", "password_confirmation" => "corta"}
        )
        |> render_submit()

      assert result =~ "debe tener entre 8 y 72 caracteres"
    end
  end
end
