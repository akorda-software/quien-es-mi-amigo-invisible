defmodule QuienEsMiAmigoInvisibleWeb.DashboardLiveTest do
  @moduledoc """
  Flujos del dashboard (SPEC 12): invitaciones pendientes con
  aceptar/rechazar, mis grupos, archivados y vacíos.
  """

  use QuienEsMiAmigoInvisibleWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import QuienEsMiAmigoInvisible.GroupsFixtures

  alias QuienEsMiAmigoInvisible.AccountsFixtures
  alias QuienEsMiAmigoInvisible.Groups

  describe "sin sesion" do
    test "redirects to login", %{conn: conn} do
      assert {:error, {:redirect, %{to: to}}} = live(conn, ~p"/dashboard")
      assert to == ~p"/users/log-in"
    end
  end

  describe "sin grupos ni invitaciones" do
    setup %{conn: conn} do
      user = AccountsFixtures.user_fixture()
      %{conn: log_in_user(conn, user)}
    end

    test "muestra estado vacio con CTA", %{conn: conn} do
      {:ok, view, html} = live(conn, ~p"/dashboard")

      assert has_element?(view, "#groups-empty")
      assert html =~ "Todavía no estás en ningún grupo"
      assert has_element?(view, "#create-group")
      refute has_element?(view, "#invitations")
    end
  end

  describe "invitaciones pendientes" do
    setup %{conn: conn} do
      creator = AccountsFixtures.user_fixture()
      group = group_fixture(creator, name: "Cena de empresa")
      invited = AccountsFixtures.user_fixture()

      invite_member(group, invited.email)

      %{conn: log_in_user(conn, invited), creator: creator, group: group, invited: invited}
    end

    test "aparece con aceptar y rechazar", %{conn: conn, group: group, invited: invited} do
      {:ok, view, html} = live(conn, ~p"/dashboard")

      assert html =~ group.name
      assert has_element?(view, "#invitations")
      assert has_element?(view, "#invitations-#{membership_of!(group, invited.email).id}")
      assert has_element?(view, "button", "Aceptar")
      assert has_element?(view, "button", "Rechazar")
    end

    test "aceptar navega al grupo y suma membresia", %{conn: conn, group: group, invited: invited} do
      {:ok, view, _html} = live(conn, ~p"/dashboard")

      view
      |> element("#invitations-#{membership_of!(group, invited.email).id} button", "Aceptar")
      |> render_click()

      assert_redirect(view, ~p"/groups/#{group.id}")

      assert reload_membership(membership_of!(group, invited.email).id).status == "aceptada"
    end

    test "rechazar elimina la invitacion", %{conn: conn, group: group, invited: invited} do
      {:ok, view, _html} = live(conn, ~p"/dashboard")

      view
      |> element("#invitations-#{membership_of!(group, invited.email).id} button", "Rechazar")
      |> render_click()

      assert_redirect(view, ~p"/dashboard")
      assert reload_membership(membership_of!(group, invited.email).id).status == "rechazada"
    end

    test "una cuenta con otro email no ve la invitacion", %{conn: conn, group: group} do
      outsider = AccountsFixtures.user_fixture()
      conn = log_in_user(conn, outsider)

      {:ok, view, html} = live(conn, ~p"/dashboard")

      refute html =~ group.name
      refute has_element?(view, "#invitations")
    end
  end

  describe "mis grupos" do
    setup %{conn: conn} do
      user = AccountsFixtures.user_fixture()
      group = group_fixture(user, name: "Familia Navidad")
      drawn = drawn_group(user, 3, %{name: "Pandilla sorteo"})

      %{conn: log_in_user(conn, user), user: user, group: group, drawn: drawn}
    end

    test "lista grupos con insignias de modalidad y estado", %{
      conn: conn,
      group: group,
      drawn: drawn
    } do
      {:ok, view, html} = live(conn, ~p"/dashboard")

      assert has_element?(view, "#groups-#{group.id}")
      assert has_element?(view, "#groups-#{drawn.group.id}")
      assert html =~ group.name
      assert html =~ drawn.group.name
      assert html =~ "Clásica"
      assert html =~ "Sorteado"
    end

    test "abrir un grupo navega a su vista", %{conn: conn, group: group} do
      {:ok, view, _html} = live(conn, ~p"/dashboard")

      view
      |> element("#groups-#{group.id} a", "Abrir")
      |> render_click()

      assert_redirect(view, ~p"/groups/#{group.id}")
    end

    test "los archivados se ocultan y el toggle los muestra", %{conn: conn, drawn: drawn} do
      Groups.archive_group(scope(drawn.creator.user), drawn.group.id)

      {:ok, view, html} = live(conn, ~p"/dashboard")
      refute html =~ drawn.group.name

      view |> element("#toggle-archived") |> render_click()
      assert_patch(view, ~p"/dashboard?archivados=1")

      assert render(view) =~ drawn.group.name
    end
  end
end
