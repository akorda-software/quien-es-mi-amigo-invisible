defmodule QuienEsMiAmigoInvisibleWeb.UserLive.ConfirmationInstructionsTest do
  use QuienEsMiAmigoInvisibleWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import QuienEsMiAmigoInvisible.AccountsFixtures
  alias QuienEsMiAmigoInvisible.Accounts
  alias QuienEsMiAmigoInvisible.Repo

  describe "confirmation instructions page" do
    test "renders the page", %{conn: conn} do
      {:ok, _lv, html} = live(conn, ~p"/users/confirm")

      assert html =~ "Reenviar confirmación"
    end

    test "sends new confirmation token when the user exists", %{conn: conn} do
      user = unconfirmed_user_fixture()

      # registration alone does not create the token: it appears when the
      # confirmation email is delivered
      refute Repo.get_by(Accounts.UserToken, user_id: user.id, context: "confirm")

      {:ok, lv, _html} = live(conn, ~p"/users/confirm")

      {:ok, _lv, html} =
        lv
        |> form("#confirmation-instructions-form", user: %{"email" => user.email})
        |> render_submit()
        |> follow_redirect(conn, ~p"/users/log-in")

      assert html =~ "Si tu email está registrado"

      # a new confirmation token exists for the user
      assert Repo.get_by(Accounts.UserToken, user_id: user.id, context: "confirm")
    end

    test "does not disclose if user is registered", %{conn: conn} do
      {:ok, lv, _html} = live(conn, ~p"/users/confirm")

      {:ok, _lv, html} =
        lv
        |> form("#confirmation-instructions-form", user: %{"email" => "idonotexist@example.com"})
        |> render_submit()
        |> follow_redirect(conn, ~p"/users/log-in")

      assert html =~ "Si tu email está registrado"
    end
  end
end
