defmodule QuienEsMiAmigoInvisibleWeb.ConversationLiveTest do
  @moduledoc """
  Flujos del chat anónimo (SPEC 9): acceso solo participantes, historial
  persistente con paginación, tiempo real entre dos usuarios conectados,
  conversaciones cerradas en solo lectura y eventos forjados sin crash.
  """

  use QuienEsMiAmigoInvisibleWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import QuienEsMiAmigoInvisible.GroupsFixtures

  alias QuienEsMiAmigoInvisible.AccountsFixtures
  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisible.Repo

  describe "acceso" do
    setup do
      creator = AccountsFixtures.user_fixture()
      setup = drawn_group(creator, 3, %{name: "Chat club"})

      giver = setup.creator
      receiver_membership = receiver_of(setup)

      receiver_user =
        Repo.get!(QuienEsMiAmigoInvisible.Accounts.User, receiver_membership.user_id)

      conversation = conversation_of!(giver.membership.id)

      %{
        setup: setup,
        conversation: conversation,
        giver: giver,
        receiver_user: receiver_user
      }
    end

    test "un no participante recibe salida amable", %{conversation: conversation} do
      outsider = AccountsFixtures.user_fixture()
      conn = Phoenix.ConnTest.build_conn() |> log_in_user(outsider)

      assert {:error, {_kind, %{to: to}}} = live(conn, ~p"/conversations/#{conversation.id}")
      assert to == ~p"/dashboard"
    end

    test "un UUID invalido no tumba la vista" do
      user = AccountsFixtures.user_fixture()
      conn = Phoenix.ConnTest.build_conn() |> log_in_user(user)

      assert {:error, {_kind, %{to: to}}} = live(conn, "/conversations/nada-de-uuid")
      assert to == ~p"/dashboard"
    end
  end

  describe "chat en tiempo real" do
    setup do
      creator = AccountsFixtures.user_fixture()
      setup = drawn_group(creator, 3, %{name: "Tiempo real"})

      giver = setup.creator
      receiver_membership = receiver_of(setup)

      receiver_user =
        Repo.get!(QuienEsMiAmigoInvisible.Accounts.User, receiver_membership.user_id)

      conversation = conversation_of!(giver.membership.id)

      %{
        setup: setup,
        conversation: conversation,
        giver: giver,
        receiver_user: receiver_user
      }
    end

    test "dos usuarios conectados ven los mensajes al instante en ambos sentidos", %{
      conversation: conversation,
      giver: giver,
      receiver_user: receiver_user
    } do
      giver_conn = Phoenix.ConnTest.build_conn() |> log_in_user(giver.user)
      receiver_conn = Phoenix.ConnTest.build_conn() |> log_in_user(receiver_user)

      {:ok, giver_view, html} = live(giver_conn, ~p"/conversations/#{conversation.id}")
      {:ok, receiver_view, _html} = live(receiver_conn, ~p"/conversations/#{conversation.id}")

      # El chat empieza vacío: sin píldora "¡Sorteo hecho!".
      refute html =~ "¡Sorteo hecho!"
      refute has_element?(giver_view, "#messages li")

      giver_view
      |> element("#message-form")
      |> render_submit(%{"message" => %{"body" => "¿Te gustan los libros?"}})

      receiver_html = render(receiver_view)
      assert receiver_html =~ "¿Te gustan los libros?"

      receiver_view
      |> element("#message-form")
      |> render_submit(%{"message" => %{"body" => "¡Pista: algo caliente!"}})

      assert render(giver_view) =~ "¡Pista: algo caliente!"
    end

    test "el mensaje llega persistido y con hora, sin nombre ni email", %{
      conversation: conversation,
      giver: giver
    } do
      giver_conn = Phoenix.ConnTest.build_conn() |> log_in_user(giver.user)

      {:ok, view, _html} = live(giver_conn, ~p"/conversations/#{conversation.id}")

      view
      |> element("#message-form")
      |> render_submit(%{"message" => %{"body" => "Hola amigo invisible"}})

      html = render(view)
      assert html =~ "Hola amigo invisible"
      assert Regex.match?(~r/\d{2}:\d{2}/, html)
      refute html =~ giver.user.email

      {:ok, %{messages: messages}} =
        Groups.list_messages(scope(giver.user), conversation.id)

      assert Enum.any?(messages, &(&1.body == "Hola amigo invisible" and &1.mine?))
    end

    test "HTML de usuario se escapa (sin inyección)", %{conversation: conversation, giver: giver} do
      giver_conn = Phoenix.ConnTest.build_conn() |> log_in_user(giver.user)

      {:ok, view, _html} = live(giver_conn, ~p"/conversations/#{conversation.id}")

      view
      |> element("#message-form")
      |> render_submit(%{"message" => %{"body" => "<script>alert('hola')</script>"}})

      html = render(view)
      refute html =~ "<script>alert"
      assert html =~ "&lt;script&gt;"
    end

    test "mensaje vacío no se envía", %{conversation: conversation, giver: giver} do
      giver_conn = Phoenix.ConnTest.build_conn() |> log_in_user(giver.user)

      {:ok, view, _html} = live(giver_conn, ~p"/conversations/#{conversation.id}")

      html =
        view
        |> element("#message-form")
        |> render_submit(%{"message" => %{"body" => "   "}})

      assert html =~ "no puede estar vacío"

      assert {:ok, %{messages: messages}} =
               Groups.list_messages(scope(giver.user), conversation.id)

      refute Enum.any?(messages, &(&1.role == "user"))
    end

    test "textarea etiquetada y reset solo al enviar bien", %{
      conversation: conversation,
      giver: giver
    } do
      giver_conn = Phoenix.ConnTest.build_conn() |> log_in_user(giver.user)

      {:ok, view, _html} = live(giver_conn, ~p"/conversations/#{conversation.id}")

      assert has_element?(view, "#message-form label", "Mensaje")

      view
      |> element("#message-form")
      |> render_submit(%{"message" => %{"body" => "se envía y se limpia"}})

      assert_push_event(view, "reset-form", %{"form" => "message-form"})

      view
      |> element("#message-form")
      |> render_submit(%{"message" => %{"body" => "  "}})

      refute_push_event(view, "reset-form", %{"form" => "message-form"})
    end
  end

  describe "paginación" do
    test "carga mensajes anteriores con before_id", %{conn: conn} do
      creator = AccountsFixtures.user_fixture()
      setup = drawn_group(creator, 3, %{name: "Charla larga"})
      giver = setup.creator
      conversation = conversation_of!(giver.membership.id)

      # 60 mensajes de usuario del giver
      for i <- 1..60 do
        {:ok, _} =
          Groups.send_message(scope(creator), conversation.id, %{"body" => "mensaje #{i}"})
      end

      {:ok, view, html} =
        conn |> log_in_user(creator) |> then(&live(&1, ~p"/conversations/#{conversation.id}"))

      assert has_element?(view, "#load-older")
      assert html =~ "mensaje 60"
      refute html =~ "mensaje 5</span>"

      view |> element("#load-older") |> render_click()

      html = render(view)
      assert html =~ "mensaje 5</span>"

      # Los anteriores quedan en orden cronológico, antes de los ya visibles.
      bodies =
        html
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("#messages [data-role=chat-message] > span:first-child")
        |> Enum.map(&LazyHTML.text/1)

      assert bodies == Enum.map(1..60, &"mensaje #{&1}")
    end
  end

  describe "eventos y estado" do
    setup do
      creator = AccountsFixtures.user_fixture()
      setup = drawn_group(creator, 3, %{name: "Eventos"})

      %{
        setup: setup,
        giver: setup.creator,
        group: setup.group,
        member: hd(setup.members)
      }
    end

    test "eventos forjados no crashean y recargan con permisos", %{
      giver: giver,
      group: group
    } do
      conversation = conversation_of!(giver.membership.id)

      {:ok, view, _html} =
        Phoenix.ConnTest.build_conn()
        |> log_in_user(giver.user)
        |> then(&live(&1, ~p"/conversations/#{conversation.id}"))

      send(view.pid, {:groups, :totally_faked, group.id, %{evil: "payload"}})
      send(view.pid, {:groups, :message_created, group.id, %{conversation_id: "no-existe"}})
      send(view.pid, {:groups, :message_created, group.id, %{conversation_id: conversation.id}})

      assert render(view) =~ group.name
    end

    test "quien es expulsado pierde el acceso al chat en vivo", %{
      group: group,
      giver: giver,
      member: member
    } do
      conversation = conversation_of!(member.membership.id)

      {:ok, view, _html} =
        Phoenix.ConnTest.build_conn()
        |> log_in_user(member.user)
        |> then(&live(&1, ~p"/conversations/#{conversation.id}"))

      Groups.remove_member(scope(giver.user), group.id, member.membership.id,
        confirm_two_left: true
      )

      assert_redirect(view, ~p"/dashboard")
    end

    test "mensajes de otra conversación del mismo grupo no aparecen", %{
      giver: giver,
      member: member
    } do
      # La conversación donde el miembro regala no la ve quien le regala a él.
      their_giving = conversation_of!(member.membership.id)
      my_giving = conversation_of!(giver.membership.id)

      {:ok, _} =
        Groups.send_message(scope(member.user), their_giving.id, %{
          "body" => "secreto ajeno super secreto"
        })

      {:ok, view, html} =
        Phoenix.ConnTest.build_conn()
        |> log_in_user(giver.user)
        |> then(&live(&1, ~p"/conversations/#{my_giving.id}"))

      refute html =~ "secreto ajeno super secreto"
      refute render(view) =~ "secreto ajeno super secreto"
    end
  end

  defp receiver_of(setup) do
    conversation = conversation_of!(setup.creator.membership.id)
    reload_membership(conversation.receiver_membership_id)
  end
end
