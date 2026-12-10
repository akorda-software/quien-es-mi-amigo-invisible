defmodule QuienEsMiAmigoInvisibleWeb.ChatsLiveTest do
  @moduledoc """
  Bandeja de chats y avisos de mensaje nuevo en cualquier pantalla.
  """

  use QuienEsMiAmigoInvisibleWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import QuienEsMiAmigoInvisible.GroupsFixtures

  alias QuienEsMiAmigoInvisible.Accounts.User
  alias QuienEsMiAmigoInvisible.AccountsFixtures
  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisible.Repo

  setup do
    creator = AccountsFixtures.user_fixture()
    setup = drawn_group(creator, 3, %{name: "Chat club"})
    giver = setup.creator
    conversation = conversation_of!(giver.membership.id)

    receiver =
      conversation.receiver_membership_id
      |> reload_membership()
      |> Map.fetch!(:user_id)
      |> then(&Repo.get!(User, &1))

    %{giver: giver.user, receiver: receiver, conversation: conversation}
  end

  defp conn_for(user), do: Phoenix.ConnTest.build_conn() |> log_in_user(user)

  describe "bandeja" do
    test "lista los dos chats del usuario con grupo y papel", %{giver: giver, conversation: c} do
      {:ok, view, _html} = live(conn_for(giver), ~p"/chats")

      assert has_element?(view, "#chats-#{c.id}[data-side=giving]", "Chat club")
      assert view |> element("#chats a[data-side=receiving]") |> has_element?()
      refute has_element?(view, "#chats-#{c.id}.inbox-row--unread")
    end

    test "los chats de un grupo archivado van aparte y marcados", ctx do
      {:ok, _} = Groups.archive_group(scope(ctx.giver), ctx.conversation.group_id)
      {:ok, view, _html} = live(conn_for(ctx.giver), ~p"/chats")

      assert has_element?(view, "#archived-chats-section")
      assert has_element?(view, "#archived_chats-#{ctx.conversation.id}.inbox-row--archived")
      refute has_element?(view, "#chats-#{ctx.conversation.id}")
    end

    test "sin grupos archivados no hay sección de archivados", %{giver: giver} do
      {:ok, view, _html} = live(conn_for(giver), ~p"/chats")

      refute has_element?(view, "#archived-chats-section")
    end

    test "marca los no leídos y se actualiza en vivo", ctx do
      {:ok, view, _html} = live(conn_for(ctx.giver), ~p"/chats")

      {:ok, _} =
        Groups.send_message(scope(ctx.receiver), ctx.conversation.id, %{"body" => "¿Qué talla?"})

      assert has_element?(view, "#chats-#{ctx.conversation.id}.inbox-row--unread", "¿Qué talla?")
    end

    test "un mensaje nuevo sube su chat arriba del todo", ctx do
      {:ok, view, _html} = live(conn_for(ctx.giver), ~p"/chats")

      [other] =
        ctx.giver
        |> scope()
        |> Groups.list_inbox()
        |> Enum.reject(&(&1.id == ctx.conversation.id))

      {:ok, _} = Groups.send_message(scope(ctx.receiver), ctx.conversation.id, %{"body" => "1"})
      assert has_element?(view, "#chats a.inbox-row:first-of-type#chats-#{ctx.conversation.id}")

      # El otro chat: escribe quien me regala.
      giver_of_me =
        Repo.get!(QuienEsMiAmigoInvisible.Groups.Conversation, other.id).giver_membership_id
        |> reload_membership()
        |> Map.fetch!(:user_id)
        |> then(&Repo.get!(User, &1))

      {:ok, _} = Groups.send_message(scope(giver_of_me), other.id, %{"body" => "2"})
      assert has_element?(view, "#chats a.inbox-row:first-of-type#chats-#{other.id}")
      assert has_element?(view, "#chats-#{other.id}.inbox-row--unread", "2")
    end

    test "cada pantalla pone su título (al navegar sin recargar no se queda el anterior)",
         ctx do
      {:ok, view, _html} = live(conn_for(ctx.giver), ~p"/chats")
      assert page_title(view) =~ "Chats"

      {:ok, view, _html} = live(conn_for(ctx.giver), ~p"/conversations/#{ctx.conversation.id}")
      assert page_title(view) =~ "Chat club"
    end

    test "sin sorteos muestra el estado vacío" do
      {:ok, view, _html} = live(conn_for(AccountsFixtures.user_fixture()), ~p"/chats")

      assert has_element?(view, "#chats-empty-state")
      refute has_element?(view, "#chats a.inbox-row")
    end
  end

  describe "avisos de mensaje nuevo" do
    test "en otra pantalla aparece un toast con enlace al chat", ctx do
      {:ok, view, _html} = live(conn_for(ctx.giver), ~p"/dashboard")

      {:ok, _} =
        Groups.send_message(scope(ctx.receiver), ctx.conversation.id, %{"body" => "Pista: café"})

      assert has_element?(view, "#flash-chat", "Pista: café")

      assert has_element?(
               view,
               ~s(#flash-chat-open[href="/conversations/#{ctx.conversation.id}"])
             )
    end

    test "tus propios mensajes no generan toast", ctx do
      {:ok, view, _html} = live(conn_for(ctx.giver), ~p"/dashboard")

      {:ok, _} = Groups.send_message(scope(ctx.giver), ctx.conversation.id, %{"body" => "Hola"})

      refute has_element?(view, "#flash-chat")
    end

    test "con el chat abierto pero la pestaña en segundo plano queda sin leer hasta volver",
         ctx do
      {:ok, view, _html} = live(conn_for(ctx.giver), ~p"/conversations/#{ctx.conversation.id}")

      # Móvil minimizado con el chat abierto.
      view
      |> element("#inbox-visibility")
      |> render_hook("inbox:visibility", %{"visible" => false})

      {:ok, _} = Groups.send_message(scope(ctx.receiver), ctx.conversation.id, %{"body" => "Eh"})

      assert has_element?(view, "[data-role=chat-message]", "Eh")
      assert Groups.count_unread_messages(scope(ctx.giver)) == 1

      # Vuelve a la pestaña: lo está viendo, pasa a leído.
      view
      |> element("#inbox-visibility")
      |> render_hook("inbox:visibility", %{"visible" => true})

      assert Groups.count_unread_messages(scope(ctx.giver)) == 0
    end

    test "dentro del propio chat no hay toast y el mensaje queda leído", ctx do
      {:ok, view, _html} = live(conn_for(ctx.giver), ~p"/conversations/#{ctx.conversation.id}")

      {:ok, _} = Groups.send_message(scope(ctx.receiver), ctx.conversation.id, %{"body" => "Eh"})

      assert has_element?(view, "[data-role=chat-message]", "Eh")
      refute has_element?(view, "#flash-chat")
      assert Groups.count_unread_messages(scope(ctx.giver)) == 0
    end
  end

  describe "conversación" do
    test "un chat recién sorteado (sin mensajes) se abre vacío", ctx do
      {:ok, view, _html} = live(conn_for(ctx.giver), ~p"/conversations/#{ctx.conversation.id}")

      assert has_element?(view, "#message-form")
      refute has_element?(view, "#messages li")
      refute has_element?(view, "#load-older")
    end

    test "muestra el grupo y el papel, y al abrirla se marca como leída", ctx do
      {:ok, _} =
        Groups.send_message(scope(ctx.receiver), ctx.conversation.id, %{"body" => "Hola"})

      assert Groups.count_unread_messages(scope(ctx.giver)) == 1

      {:ok, view, _html} = live(conn_for(ctx.giver), ~p"/conversations/#{ctx.conversation.id}")

      assert has_element?(view, "#conversation-group", "Chat club")
      assert has_element?(view, "#conversation-context .chat-context__role--giving")
      assert has_element?(view, "#back-to-chats[href='/chats']")
      assert Groups.count_unread_messages(scope(ctx.giver)) == 0
    end
  end
end
