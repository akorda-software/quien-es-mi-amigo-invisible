defmodule QuienEsMiAmigoInvisible.GroupsInboxTest do
  @moduledoc """
  Bandeja de chats: listado de todas las conversaciones del usuario,
  contador de no leídos, marcado como leído y avisos por usuario.
  """

  use QuienEsMiAmigoInvisible.DataCase, async: true

  alias QuienEsMiAmigoInvisible.AccountsFixtures
  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisible.GroupsFixtures

  # A regala a B dentro del grupo sorteado.
  defp pair(setup) do
    [giver | _] = setup.members
    conversation = GroupsFixtures.conversation_of!(giver.membership.id)

    receiver =
      Enum.find(
        [setup.creator | setup.members],
        &(&1.membership.id == conversation.receiver_membership_id)
      )

    %{giver: giver, receiver: receiver, conversation: conversation}
  end

  describe "list_inbox/2" do
    test "clásica: lista las dos conversaciones con grupo, lado y nombre solo al regalar" do
      creator = AccountsFixtures.user_fixture()
      setup = GroupsFixtures.drawn_group(creator, 4, %{name: "Navidad familia"})
      %{giver: giver, conversation: conversation} = pair(setup)

      inbox = Groups.list_inbox(scope(giver.user))

      assert length(inbox) == 2
      assert Enum.all?(inbox, &(&1.group_name == "Navidad familia"))

      giving = Enum.find(inbox, &(&1.side == :giving))
      receiving = Enum.find(inbox, &(&1.side == :receiving))

      assert giving.id == conversation.id
      assert is_binary(giving.peer_name)
      assert giving.peer_color == nil
      assert receiving.peer_name == nil
      assert receiving.peer_color == nil
      assert giving.can_send?
    end

    test "ciega: al regalar se ve el color, nunca el nombre" do
      creator = AccountsFixtures.user_fixture()
      setup = GroupsFixtures.drawn_group(creator, 4, %{mode: "ciega"})
      %{giver: giver} = pair(setup)

      giving = Enum.find(Groups.list_inbox(scope(giver.user)), &(&1.side == :giving))

      assert giving.peer_name == nil
      assert is_binary(giving.peer_color)
    end

    test "incluye el último mensaje y ordena por actividad reciente" do
      creator = AccountsFixtures.user_fixture()
      setup = GroupsFixtures.drawn_group(creator, 4)
      %{giver: giver, receiver: receiver, conversation: conversation} = pair(setup)

      {:ok, _} =
        Groups.send_message(scope(receiver.user), conversation.id, %{"body" => "¿Talla?"})

      [first | _] = Groups.list_inbox(scope(giver.user))

      assert first.id == conversation.id
      assert first.last_message.body == "¿Talla?"
      refute first.last_message.mine?
    end

    test "quien no participa no ve conversaciones ajenas" do
      creator = AccountsFixtures.user_fixture()
      GroupsFixtures.drawn_group(creator, 4)
      outsider = AccountsFixtures.user_fixture()

      assert Groups.list_inbox(scope(outsider)) == []
      assert Groups.count_unread_messages(scope(outsider)) == 0
    end
  end

  describe "no leídos" do
    setup do
      creator = AccountsFixtures.user_fixture()
      setup = GroupsFixtures.drawn_group(creator, 4)
      pair(setup)
    end

    test "tras el sorteo no hay nada sin leer (los mensajes de sistema no cuentan)", ctx do
      assert Groups.count_unread_messages(scope(ctx.giver.user)) == 0
      assert Groups.count_unread_messages(scope(ctx.receiver.user)) == 0
    end

    test "cuenta los mensajes de la otra persona, no los propios", ctx do
      {:ok, _} =
        Groups.send_message(scope(ctx.receiver.user), ctx.conversation.id, %{"body" => "a"})

      {:ok, _} =
        Groups.send_message(scope(ctx.receiver.user), ctx.conversation.id, %{"body" => "b"})

      assert Groups.count_unread_messages(scope(ctx.giver.user)) == 2
      assert Groups.count_unread_messages(scope(ctx.receiver.user)) == 0

      entry = Enum.find(Groups.list_inbox(scope(ctx.giver.user)), &(&1.id == ctx.conversation.id))
      assert entry.unread_count == 2
    end

    test "marcar como leída pone el contador a cero solo para tu lado", ctx do
      {:ok, _} =
        Groups.send_message(scope(ctx.receiver.user), ctx.conversation.id, %{"body" => "a"})

      {:ok, _} = Groups.send_message(scope(ctx.giver.user), ctx.conversation.id, %{"body" => "b"})

      assert :ok = Groups.mark_conversation_read(scope(ctx.giver.user), ctx.conversation.id)

      assert Groups.count_unread_messages(scope(ctx.giver.user)) == 0
      assert Groups.count_unread_messages(scope(ctx.receiver.user)) == 1
    end

    test "no se puede marcar una conversación ajena", ctx do
      outsider = AccountsFixtures.user_fixture()

      assert {:error, :not_found} =
               Groups.mark_conversation_read(scope(outsider), ctx.conversation.id)
    end
  end

  describe "avisos de bandeja" do
    setup do
      creator = AccountsFixtures.user_fixture()
      setup = GroupsFixtures.drawn_group(creator, 4)
      Map.put(pair(setup), :setup, setup)
    end

    test "un mensaje avisa a los dos participantes y a nadie más", ctx do
      conversation_id = ctx.conversation.id
      parent = self()

      # Cada oyente reenvía al test todo lo que llega a su bandeja mientras
      # dure el test (sin plazos: no depende de la carga de la máquina).
      listen = fn user ->
        spawn_link(fn ->
          Groups.subscribe_inbox(scope(user))
          send(parent, {:ready, self()})

          forward = fn forward ->
            receive do
              msg ->
                send(parent, {:got, user.id, msg})
                forward.(forward)
            end
          end

          forward.(forward)
        end)
      end

      bystander =
        Enum.find(
          [ctx.setup.creator | ctx.setup.members],
          &(&1.user.id not in [ctx.giver.user.id, ctx.receiver.user.id])
        )

      for user <- [ctx.giver.user, ctx.receiver.user, bystander.user] do
        pid = listen.(user)
        assert_receive {:ready, ^pid}
      end

      {:ok, _} = Groups.send_message(scope(ctx.giver.user), conversation_id, %{"body" => "hola"})

      giver_id = ctx.giver.user.id
      receiver_id = ctx.receiver.user.id
      bystander_id = bystander.user.id

      assert_receive {:got, ^giver_id,
                      {:inbox, :message_created, %{conversation_id: ^conversation_id}}}

      assert_receive {:got, ^receiver_id,
                      {:inbox, :message_created, %{conversation_id: ^conversation_id}}}

      # Los avisos a los participantes ya llegaron; al tercero no le llega nada.
      refute_receive {:got, ^bystander_id, _}, 200
    end

    test "marcar como leída avisa a tu propia bandeja", ctx do
      {:ok, _} =
        Groups.send_message(scope(ctx.receiver.user), ctx.conversation.id, %{"body" => "a"})

      Groups.subscribe_inbox(scope(ctx.giver.user))

      :ok = Groups.mark_conversation_read(scope(ctx.giver.user), ctx.conversation.id)

      conversation_id = ctx.conversation.id
      assert_receive {:inbox, :read, %{conversation_id: ^conversation_id}}

      # Sin nada nuevo que leer no se repite el aviso.
      :ok = Groups.mark_conversation_read(scope(ctx.giver.user), ctx.conversation.id)
      refute_receive {:inbox, :read, _}
    end

    test "enviar no marca nada como leído ni avisa a tus pestañas de lectura", ctx do
      Groups.subscribe_inbox(scope(ctx.giver.user))
      {:ok, _} = Groups.send_message(scope(ctx.giver.user), ctx.conversation.id, %{"body" => "a"})
      :ok = Groups.mark_conversation_read(scope(ctx.giver.user), ctx.conversation.id)

      assert_receive {:inbox, :message_created, %{sender_user_id: sender}}
      assert sender == ctx.giver.user.id
      refute_receive {:inbox, :read, _}
    end

    test "cambiar la fecha o el lugar no recarga las bandejas; archivar sí", ctx do
      creator = ctx.setup.creator.user
      Groups.subscribe_inbox(scope(creator))

      {:ok, _} =
        Groups.update_group(scope(creator), ctx.setup.group.id, %{"exchange_place" => "Casa"})

      refute_receive {:inbox, :refresh, _}

      # Archivar sí cambia la bandeja (ya no se puede escribir).
      {:ok, _} = Groups.archive_group(scope(creator), ctx.setup.group.id)

      assert_receive {:inbox, :refresh, _}
    end
  end

  describe "rendimiento de las consultas" do
    test "el último mensaje y los no leídos salen bien con muchos mensajes" do
      creator = AccountsFixtures.user_fixture()

      %{giver: giver, receiver: receiver, conversation: c} =
        pair(GroupsFixtures.drawn_group(creator, 3))

      for i <- 1..40 do
        {:ok, _} = Groups.send_message(scope(receiver.user), c.id, %{"body" => "m#{i}"})
      end

      :ok = Groups.mark_conversation_read(scope(giver.user), c.id)
      {:ok, _} = Groups.send_message(scope(receiver.user), c.id, %{"body" => "última"})

      [entry] = Groups.list_inbox(scope(giver.user), only: c.id)
      assert entry.last_message.body == "última"
      assert entry.unread_count == 1
      assert Groups.count_unread_messages(scope(giver.user)) == 1
    end
  end

  defp scope(user), do: GroupsFixtures.scope(user)
end
