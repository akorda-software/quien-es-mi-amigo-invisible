defmodule QuienEsMiAmigoInvisibleWeb.UserLive.ProfileTest do
  use QuienEsMiAmigoInvisibleWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import QuienEsMiAmigoInvisible.AccountsFixtures
  alias QuienEsMiAmigoInvisible.Accounts

  describe "profile page" do
    test "renders the profile with the avatar initial and the email", %{conn: conn} do
      user = user_fixture()

      {:ok, _lv, html} =
        conn
        |> log_in_user(user)
        |> live(~p"/users/profile")

      assert html =~ "Mi cuenta"
      assert html =~ user.name
      assert html =~ user.email
      assert html =~ String.upcase(String.first(user.name))
    end

    test "redirects if user is not logged in", %{conn: conn} do
      assert {:error, redirect} = live(conn, ~p"/users/profile")

      assert {:redirect, %{to: path, flash: flash}} = redirect
      assert path == ~p"/users/log-in"
      assert %{"error" => "Debes iniciar sesión para acceder a esta página."} = flash
    end

    test "updates the visible name", %{conn: conn} do
      user = user_fixture()

      {:ok, lv, _html} =
        conn
        |> log_in_user(user)
        |> live(~p"/users/profile")

      assert lv
             |> form("#profile-form", user: %{"name" => "Nombre Nuevo"})
             |> render_submit() =~ "Perfil actualizado"

      assert Accounts.get_user!(user.id).name == "Nombre Nuevo"
    end

    test "renders errors for an invalid name", %{conn: conn} do
      user = user_fixture()

      {:ok, lv, _html} =
        conn
        |> log_in_user(user)
        |> live(~p"/users/profile")

      assert lv
             |> form("#profile-form", user: %{"name" => "x"})
             |> render_submit() =~ "debe tener entre 2 y 60 caracteres"

      refute Accounts.get_user!(user.id).name == "x"
    end
  end
end
