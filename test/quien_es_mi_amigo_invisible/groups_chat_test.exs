defmodule QuienEsMiAmigoInvisible.GroupsChatTest do
  @moduledoc """
  Tests de conversaciones y mensajes anónimos (SPEC secciones 8.3 y 9):
  doble vista por participante, etiquetas por modalidad, privacidad entre
  miembros, mensajes de sistema, paginación y conversaciones cerradas.
  """

  use QuienEsMiAmigoInvisible.DataCase, async: true

  alias QuienEsMiAmigoInvisible.AccountsFixtures
  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisible.GroupsFixtures
  alias QuienEsMiAmigoInvisible.Repo

  defp conversations_of(user, group_id) do
    {:ok, view} = Groups.get_group_view(scope(user), group_id)
    view.conversations
  end

  describe "vista de conversaciones tras el sorteo" do
    setup do
      creator = AccountsFixtures.user_fixture()

      setup_ctx =
        GroupsFixtures.drawn_group(creator, 4, %{
          wishlist_enabled: true,
          budget_enabled: true,
          budget_amount: Decimal.new("20")
        })

      %{setup: setup_ctx}
    end

    test "cada participante ve exactamente sus dos conversaciones", %{
      setup: setup
    } do
      Enum.each(setup.members, fn member ->
        conversations = conversations_of(member.user, setup.group.id)
        assert length(conversations) == 2

        sides = Enum.map(conversations, & &1.side) |> Enum.sort()
        assert sides == [:giving, :receiving]
      end)
    end

    test "clasica: el giver ve nombre y wishlist del destinatario; el receiver ve anonimo",
         %{setup: setup} do
      giver = hd(setup.members)

      giving = Enum.find(conversations_of(giver.user, setup.group.id), &(&1.side == :giving))
      conversation = GroupsFixtures.conversation_of!(giver.membership.id)
      {:ok, dto} = Groups.get_conversation(scope(giver.user), conversation.id)

      assert dto.side == :giving
      assert dto.can_send?
      assert dto.peer.name != nil
      assert dto.peer.color == nil

      receiver_membership =
        Repo.get!(QuienEsMiAmigoInvisible.Groups.Membership, conversation.receiver_membership_id)

      {:ok, _} =
        Groups.update_wishlist(
          scope(Repo.get!(QuienEsMiAmigoInvisible.Accounts.User, receiver_membership.user_id)),
          setup.group.id,
          %{wishlist: "me gustan los libros"}
        )

      {:ok, dto} = Groups.get_conversation(scope(giver.user), conversation.id)
      assert dto.peer.wishlist == "me gustan los libros"

      assert giving.label ==
               Repo.get!(QuienEsMiAmigoInvisible.Accounts.User, receiver_membership.user_id).name

      receiver_scope =
        scope(Repo.get!(QuienEsMiAmigoInvisible.Accounts.User, receiver_membership.user_id))

      {:ok, dto} = Groups.get_conversation(receiver_scope, conversation.id)
      assert dto.side == :receiving
      assert dto.peer == nil
    end

    test "ciega: solo color destino y color propio; nunca nombres", _ do
      creator = AccountsFixtures.user_fixture()
      setup = GroupsFixtures.drawn_group(creator, 4, %{mode: "ciega", wishlist_enabled: true})
      giver = hd(setup.members)

      conversation = GroupsFixtures.conversation_of!(giver.membership.id)
      {:ok, dto} = Groups.get_conversation(scope(giver.user), conversation.id)

      assert dto.side == :giving
      assert dto.peer.color != nil
      assert dto.peer.name == nil
      assert dto.own_color != nil
      assert dto.peer.color != dto.own_color

      receiver_membership =
        Repo.get!(QuienEsMiAmigoInvisible.Groups.Membership, conversation.receiver_membership_id)

      dto_inspect = inspect(dto)
      receiver = Repo.get!(QuienEsMiAmigoInvisible.Accounts.User, receiver_membership.user_id)
      refute String.contains?(dto_inspect, receiver.name)

      receiver_scope =
        scope(Repo.get!(QuienEsMiAmigoInvisible.Accounts.User, receiver_membership.user_id))

      {:ok, dto} = Groups.get_conversation(receiver_scope, conversation.id)
      assert dto.side == :receiving
      assert dto.peer == nil
      assert dto.own_color != nil
    end

    test "un miembro del grupo no puede abrir conversaciones ajenas", %{setup: setup} do
      conversation = conversation_without_creator!(setup)

      outsider =
        Enum.find(setup.members, fn member ->
          member.membership.id != conversation.giver_membership_id and
            member.membership.id != conversation.receiver_membership_id
        end)

      assert outsider != nil

      assert {:error, :not_found} = Groups.get_conversation(scope(outsider.user), conversation.id)
      assert {:error, :not_found} = Groups.list_messages(scope(outsider.user), conversation.id)

      assert {:error, :not_found} =
               Groups.send_message(scope(outsider.user), conversation.id, %{body: "colado"})

      assert {:error, :not_found} =
               Groups.get_conversation(scope(setup.creator.user), conversation.id)
    end

    test "el creador tampoco tiene super-poder de lectura", %{setup: setup} do
      conversation = conversation_without_creator!(setup)

      assert {:error, :not_found} =
               Groups.get_conversation(scope(setup.creator.user), conversation.id)
    end
  end

  describe "send_message/3 y list_messages/3" do
    setup do
      creator = AccountsFixtures.user_fixture()
      setup_ctx = GroupsFixtures.drawn_group(creator, 4)
      giver = hd(setup_ctx.members)

      conversation = GroupsFixtures.conversation_of!(giver.membership.id)

      receiver_membership =
        Repo.get!(QuienEsMiAmigoInvisible.Groups.Membership, conversation.receiver_membership_id)

      receiver =
        Repo.get!(QuienEsMiAmigoInvisible.Accounts.User, receiver_membership.user_id)

      %{
        creator: creator,
        setup: setup_ctx,
        giver: giver,
        receiver: receiver,
        conversation: conversation
      }
    end

    test "envia, lista y distingue mio/suyo sin exponer autores", %{
      giver: giver,
      receiver: receiver,
      conversation: conversation
    } do
      :ok = Groups.subscribe(scope(receiver), conversation.group_id)

      assert {:ok, %{role: "user", body: "hola quien seas", mine?: true}} =
               Groups.send_message(scope(giver.user), conversation.id, %{body: "hola quien seas"})

      assert_received {:groups, :message_created, group_id, %{conversation_id: conversation_id}}
      assert conversation_id == conversation.id
      assert group_id == conversation.group_id

      {:ok, %{messages: [dto]}} = Groups.list_messages(scope(giver.user), conversation.id)

      assert dto.body == "hola quien seas"
      assert dto.mine?
      assert dto.inserted_at

      assert dto |> Map.keys() |> Enum.sort() ==
               [:body, :id, :inserted_at, :mine?, :role]

      {:ok, %{messages: messages}} = Groups.list_messages(scope(receiver), conversation.id)
      assert [%{mine?: false}] = Enum.filter(messages, &(&1.role == "user"))
    end

    test "tras el sorteo el chat empieza vacío para ambos lados", %{
      giver: giver,
      receiver: receiver,
      conversation: conversation
    } do
      assert {:ok, %{messages: [], has_more?: false}} =
               Groups.list_messages(scope(giver.user), conversation.id)

      assert {:ok, %{messages: []}} = Groups.list_messages(scope(receiver), conversation.id)
    end

    test "valida cuerpo vacio y demasiado largo", %{giver: giver, conversation: conversation} do
      assert {:error, changeset} =
               Groups.send_message(scope(giver.user), conversation.id, %{body: "   "})

      assert changeset.errors[:body]

      assert {:error, changeset} =
               Groups.send_message(scope(giver.user), conversation.id, %{
                 body: String.duplicate("x", 2001)
               })

      assert changeset.errors[:body]
    end

    test "paginacion: ultimos 30 y cursor hacia atras", %{
      giver: giver,
      receiver: receiver,
      conversation: conversation
    } do
      for i <- 1..60 do
        {:ok, _} =
          Groups.send_message(scope(giver.user), conversation.id, %{body: "mensaje #{i}"})
      end

      {:ok, %{messages: page1, has_more?: true}} =
        Groups.list_messages(scope(giver.user), conversation.id)

      assert length(page1) == 30
      assert hd(page1).body == "mensaje 31"
      assert List.last(page1).body == "mensaje 60"

      {:ok, %{messages: page2, has_more?: false}} =
        Groups.list_messages(scope(giver.user), conversation.id, before_id: hd(page1).id)

      assert length(page2) == 30
      assert hd(page2).body == "mensaje 1"
      assert List.last(page2).body == "mensaje 30"

      {:ok, %{messages: page2_rx}} =
        Groups.list_messages(scope(receiver), conversation.id, before_id: hd(page1).id)

      assert length(page2_rx) == 30
      assert hd(page2_rx).body == "mensaje 1"

      assert {:error, :invalid_cursor} =
               Groups.list_messages(scope(giver.user), conversation.id,
                 before_id: Ecto.UUID.generate()
               )
    end

    test "conversacion cerrada por abandono: legible pero solo lectura", %{
      creator: creator
    } do
      {setup, leaver} = leaveable_setup(creator)
      conversation = GroupsFixtures.conversation_of!(leaver.membership.id)

      receiver_membership =
        Repo.get!(QuienEsMiAmigoInvisible.Groups.Membership, conversation.receiver_membership_id)

      receiver = Repo.get!(QuienEsMiAmigoInvisible.Accounts.User, receiver_membership.user_id)

      {:ok, _} =
        Groups.send_message(scope(receiver), conversation.id, %{body: "antes de irme"})

      {:ok, _} = Groups.leave_group(scope(leaver.user), setup.group.id)

      {:ok, dto} = Groups.get_conversation(scope(receiver), conversation.id)
      assert dto.status == "closed"
      assert dto.can_send? == false
      assert dto.closed_reason == "abandono"

      {:ok, %{messages: messages}} = Groups.list_messages(scope(receiver), conversation.id)
      assert Enum.any?(messages, &(&1.body == "antes de irme"))
      assert Enum.any?(messages, &String.contains?(&1.body, "cerrado"))

      assert {:error, :conversation_closed} =
               Groups.send_message(scope(receiver), conversation.id, %{body: "no puedo"})
    end

    test "envios rapidos conservan orden cronologico estable y el cursor pagina exacto",
         %{giver: giver, conversation: conversation} do
      for i <- 1..30 do
        {:ok, _} =
          Groups.send_message(scope(giver.user), conversation.id, %{body: "rapido #{i}"})
      end

      {:ok, %{messages: page}} = Groups.list_messages(scope(giver.user), conversation.id)

      user_messages = Enum.filter(page, &(&1.role == "user"))

      assert Enum.map(user_messages, & &1.body) ==
               Enum.map(1..30, &"rapido #{&1}")

      assert DateTime.compare(List.last(page).inserted_at, hd(page).inserted_at) in [:gt, :eq]

      anchor = Enum.at(page, 20)

      {:ok, %{messages: older}} =
        Groups.list_messages(scope(giver.user), conversation.id, before_id: anchor.id)

      assert length(older) == 20
      assert List.last(older).id == Enum.at(page, 19).id
      assert List.last(older).body == Enum.at(page, 19).body
      refute Enum.any?(older, &(&1.id == anchor.id))
    end
  end

  describe "conversaciones cerradas y archivadas (privacidad y solo lectura)" do
    test "cerrada no expone nombre/color/wishlist del antiguo receiver y label generica" do
      creator = AccountsFixtures.user_fixture()

      {setup, leaver} =
        Enum.reduce_while(1..60, nil, fn i, _ ->
          setup_ctx =
            GroupsFixtures.drawn_group(
              creator,
              4,
              %{mode: "ciega", wishlist_enabled: true},
              {i, i, i}
            )

          assignments =
            GroupsFixtures.active_conversations(setup_ctx.group.id)
            |> Map.new(&{&1.giver_membership_id, &1.receiver_membership_id})

          candidate =
            Enum.find(setup_ctx.members, fn member ->
              assignments[assignments[member.membership.id]] != member.membership.id
            end)

          if candidate, do: {:halt, {setup_ctx, candidate}}, else: {:cont, nil}
        end)

      # Conversacion donde el que se va era RECEIVER: el giver superviviente
      # la conservara cerrada en su lado :giving (el caso de fuga).
      conversation =
        Repo.get_by!(QuienEsMiAmigoInvisible.Groups.Conversation,
          group_id: setup.group.id,
          receiver_membership_id: leaver.membership.id,
          status: "active"
        )

      {:ok, _} =
        Groups.update_wishlist(scope(leaver.user), setup.group.id, %{wishlist: "regalo xxl"})

      {:ok, _} = Groups.leave_group(scope(leaver.user), setup.group.id)

      giver_membership =
        Repo.get!(QuienEsMiAmigoInvisible.Groups.Membership, conversation.giver_membership_id)

      giver = Repo.get!(QuienEsMiAmigoInvisible.Accounts.User, giver_membership.user_id)

      {:ok, dto} = Groups.get_conversation(scope(giver), conversation.id)

      assert dto.status == "closed"
      assert dto.side == :giving
      assert dto.peer == nil
      assert dto.can_send? == false

      {:ok, view} = Groups.get_group_view(scope(giver), setup.group.id)

      closed = Enum.find(view.conversations, &(&1.status == "closed"))
      assert closed.side == :giving
      assert closed.label == nil

      leaver_color =
        Repo.get!(QuienEsMiAmigoInvisible.Groups.Membership, leaver.membership.id).secret_color

      assert leaver_color != nil

      assert inspect(dto) |> String.contains?("regalo xxl") == false
      assert inspect(dto) |> String.contains?(leaver_color) == false
      assert inspect(view) |> String.contains?(leaver_color) == false
    end

    test "grupo archivado: chats legibles pero can_send false y envio bloqueado" do
      creator = AccountsFixtures.user_fixture()
      setup = GroupsFixtures.drawn_group(creator, 4)
      giver = hd(setup.members)

      {:ok, _} =
        Groups.send_message(
          scope(giver.user),
          GroupsFixtures.conversation_of!(giver.membership.id).id,
          %{body: "hola"}
        )

      {:ok, _} = Groups.archive_group(scope(creator), setup.group.id)

      conversation = GroupsFixtures.conversation_of!(giver.membership.id)

      {:ok, dto} = Groups.get_conversation(scope(giver.user), conversation.id)
      assert dto.can_send? == false
      assert dto.peer != nil

      {:ok, %{messages: messages}} = Groups.list_messages(scope(giver.user), conversation.id)
      assert Enum.any?(messages, &(&1.body == "hola"))

      assert {:error, :group_archived} =
               Groups.send_message(scope(giver.user), conversation.id, %{body: "no"})
    end
  end

  # Conversación activa donde el creador NO es participante: en un sorteo
  # de N, el creador es giver en una y receiver en otra; elegir la del
  # primer miembro asume que el creador no es su receiver (flaky). Se
  # busca una conversación entre terceros: ninguna de las dos puntas
  # es la membresía del creador.
  defp conversation_without_creator!(setup) do
    creator_membership_id = setup.creator.membership.id

    Enum.find(GroupsFixtures.active_conversations(setup.group.id), fn conversation ->
      conversation.giver_membership_id != creator_membership_id and
        conversation.receiver_membership_id != creator_membership_id
    end)
  end

  # Sorteo de 4 donde existe un miembro (no creador) fuera de ciclos de
  # dos: puede abandonar sin chocar con :reciprocal_cycle.
  defp leaveable_setup(creator) do
    Enum.reduce_while(1..60, nil, fn i, _ ->
      setup_ctx = GroupsFixtures.drawn_group(creator, 4, %{}, {i, i, i})

      active = GroupsFixtures.active_conversations(setup_ctx.group.id)

      assignments =
        Map.new(active, &{&1.giver_membership_id, &1.receiver_membership_id})

      leaver =
        Enum.find(setup_ctx.members, fn member ->
          assignments[assignments[member.membership.id]] != member.membership.id
        end)

      if leaver do
        {:halt, {setup_ctx, leaver}}
      else
        {:cont, nil}
      end
    end)
  end

  defp scope(user), do: QuienEsMiAmigoInvisible.Accounts.Scope.for_user(user)
end
