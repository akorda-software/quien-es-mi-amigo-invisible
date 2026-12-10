defmodule QuienEsMiAmigoInvisibleWeb.JoinControllerTest do
  @moduledoc """
  Página del enlace de invitación: sin sesión (billete, crear cuenta o
  entrar, y vuelta aquí tras el login), con sesión (unirse) y enlaces que
  ya no valen.
  """

  use QuienEsMiAmigoInvisibleWeb.ConnCase, async: true

  alias QuienEsMiAmigoInvisible.AccountsFixtures
  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisible.GroupsFixtures

  setup do
    creator = AccountsFixtures.user_fixture()
    group = GroupsFixtures.group_fixture(creator, name: "Amigo invisible del curro")
    {:ok, token} = Groups.invite_link(GroupsFixtures.scope(creator), group.id)
    %{creator: creator, group: group, token: token}
  end

  defp doc(conn), do: conn |> html_response(conn.status) |> LazyHTML.from_document()
  defp has?(doc, selector), do: LazyHTML.query(doc, selector) |> Enum.count() > 0

  test "sin sesión: billete del grupo, crear cuenta o entrar, y vuelta aquí", ctx do
    conn = get(build_conn(), ~p"/join/#{ctx.token}")
    doc = doc(conn)

    assert has?(doc, "#join-ticket")

    assert LazyHTML.query(doc, "#join-ticket h1") |> LazyHTML.text() =~
             "Amigo invisible del curro"

    assert has?(doc, "#join-register")
    assert has?(doc, "#join-login")
    refute has?(doc, "#join-form")
    assert get_session(conn, :user_return_to) == ~p"/join/#{ctx.token}"

    # Vista previa propia al compartirlo, pero sin indexar.
    assert LazyHTML.query(doc, ~s(meta[property="og:title"])) |> LazyHTML.attribute("content") ==
             ["Te invitan al amigo invisible «Amigo invisible del curro»"]

    assert LazyHTML.query(doc, ~s(meta[name="robots"])) |> LazyHTML.attribute("content") ==
             ["noindex, nofollow"]
  end

  test "con sesión se une con un clic y va al grupo", ctx do
    user = AccountsFixtures.user_fixture()
    conn = build_conn() |> log_in_user(user)

    assert conn |> get(~p"/join/#{ctx.token}") |> doc() |> has?("#join-form")

    conn = post(conn, ~p"/join/#{ctx.token}")
    assert redirected_to(conn) == ~p"/groups/#{ctx.group.id}"
    assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "Ya estás dentro"

    # Ya dentro: el enlace lleva directo al grupo.
    conn = build_conn() |> log_in_user(user) |> get(~p"/join/#{ctx.token}")
    assert redirected_to(conn) == ~p"/groups/#{ctx.group.id}"
  end

  test "unirse sin sesión manda a entrar y recuerda el enlace", ctx do
    conn = post(build_conn(), ~p"/join/#{ctx.token}")

    assert redirected_to(conn) == ~p"/users/log-in"
    assert get_session(conn, :user_return_to) == ~p"/join/#{ctx.token}"
  end

  test "enlace que no existe o cambiado: aviso amable", ctx do
    {:ok, _new} = Groups.reset_invite_link(GroupsFixtures.scope(ctx.creator), ctx.group.id)

    conn = get(build_conn(), ~p"/join/#{ctx.token}")
    assert conn.status == 404
    assert conn |> doc() |> has?("#join-invalid")
  end

  test "vista previa: URL propia, imagen genérica y, cuando existe, la del grupo", ctx do
    meta = fn conn, property ->
      conn
      |> get(~p"/join/#{ctx.token}")
      |> doc()
      |> LazyHTML.query(~s(meta[property="#{property}"]))
      |> LazyHTML.attribute("content")
      |> List.first()
    end

    assert meta.(build_conn(), "og:url") =~ "/join/#{ctx.token}"
    assert meta.(build_conn(), "og:image") =~ "/images/og-invite-es.png"

    png =
      <<137, 80, 78, 71, 13, 10, 26, 10, 13::32, "IHDR", 1200::32, 630::32, 8, 6, 0, 0, 0, 0::32>>

    {:ok, _} = Groups.put_invite_image(GroupsFixtures.scope(ctx.creator), ctx.group.id, png, "k1")

    assert meta.(build_conn(), "og:image") =~ "/join/#{ctx.token}/image.png?v=k1"

    conn = get(build_conn(), ~p"/join/#{ctx.token}/image.png")
    assert conn.status == 200
    assert get_resp_header(conn, "content-type") == ["image/png"]
    assert conn.resp_body == png

    assert get(build_conn(), "/join/otro/image.png").status == 404
  end
end
