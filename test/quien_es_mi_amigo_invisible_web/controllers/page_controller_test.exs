defmodule QuienEsMiAmigoInvisibleWeb.PageControllerTest do
  use QuienEsMiAmigoInvisibleWeb.ConnCase

  test "GET / muestra la landing pública", %{conn: conn} do
    conn = get(conn, ~p"/")
    html = html_response(conn, 200)
    assert html =~ "Amigo invisible online y gratis"
    assert html =~ "Clásica"
    assert html =~ "Ciega por colores"
    assert html =~ ~p"/users/register"
    assert html =~ ~p"/users/log-in"
    assert html =~ ~s(id="landing-cta-register")
    assert html =~ ~s(id="landing-cta-login")
    refute html =~ ~s(id="landing-cta-dashboard")
  end

  test "GET / en el dominio inglés usa nombres y marca en inglés", %{conn: conn} do
    html = %{conn | host: "en.localhost"} |> get(~p"/") |> html_response(200)
    doc = LazyHTML.from_document(html)

    assert doc |> LazyHTML.query("#site-logo .logo2__bar") |> LazyHTML.text() =~ "Secret Santa"

    assert doc |> LazyHTML.query(".names li") |> Enum.map(&LazyHTML.text/1) |> Enum.take(2) ==
             ["Emma", "Jack"]

    assert [_] =
             doc
             |> LazyHTML.query("#scratch-ticket[data-label-again='Another ticket']")
             |> Enum.to_list()

    refute html =~ "Marta"
  end

  test "GET / con sesión muestra el contador de chats sin leer", %{conn: conn} do
    creator = QuienEsMiAmigoInvisible.AccountsFixtures.user_fixture()
    setup = QuienEsMiAmigoInvisible.GroupsFixtures.drawn_group(creator, 3)

    conversation =
      QuienEsMiAmigoInvisible.GroupsFixtures.conversation_of!(setup.creator.membership.id)

    sender =
      Enum.find(setup.members, &(&1.membership.id == conversation.receiver_membership_id))

    {:ok, _} =
      QuienEsMiAmigoInvisible.Groups.send_message(
        QuienEsMiAmigoInvisible.GroupsFixtures.scope(sender.user),
        conversation.id,
        %{"body" => "hola"}
      )

    html = conn |> log_in_user(creator) |> get(~p"/") |> html_response(200)
    badge = html |> LazyHTML.from_document() |> LazyHTML.query("#nav-chats-badge")

    assert LazyHTML.text(badge) |> String.trim() == "1"

    assert LazyHTML.attribute(badge, "hidden") == []
  end

  test "GET / con sesión enlaza al dashboard", %{conn: conn} do
    %{conn: conn} = register_and_log_in_user(%{conn: conn})
    conn = get(conn, ~p"/")
    html = html_response(conn, 200)
    assert html =~ "Ir a mis grupos"
    assert html =~ ~s(id="landing-cta-dashboard")
    assert html =~ "/dashboard"
    refute html =~ ~s(id="landing-cta-register")
  end

  test "sin sesión la cabecera trae el menú de hamburguesa (móvil)", %{conn: conn} do
    doc = conn |> get(~p"/") |> html_response(200) |> LazyHTML.from_document()

    assert LazyHTML.query(doc, "#guest-menu #nav-login-menu") |> Enum.count() == 1
    assert LazyHTML.query(doc, "#guest-menu #nav-register-menu") |> Enum.count() == 1
    assert LazyHTML.query(doc, "#guest-menu #nav-language-guest-menu") |> Enum.count() == 1
    assert LazyHTML.query(doc, "#user-menu") |> Enum.count() == 0
  end

  test "con sesión no hay menú de hamburguesa, sí el de usuario", %{conn: conn} do
    %{conn: conn} = register_and_log_in_user(%{conn: conn})
    doc = conn |> get(~p"/") |> html_response(200) |> LazyHTML.from_document()

    assert LazyHTML.query(doc, "#guest-menu") |> Enum.count() == 0
    assert LazyHTML.query(doc, "#user-menu") |> Enum.count() == 1
  end
end
