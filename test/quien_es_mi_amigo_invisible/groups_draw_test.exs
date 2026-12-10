defmodule QuienEsMiAmigoInvisible.GroupsDrawTest do
  @moduledoc """
  Tests del sorteo y de la reparación de cadena a través del contexto
  (SPEC secciones 6, 7 y 8): precondiciones, efectos atómicos, idempotencia,
  derangement con exclusiones, colores secretos, privacidad del mapa y
  abandono post-sorteo.
  """

  use QuienEsMiAmigoInvisible.DataCase, async: true

  alias QuienEsMiAmigoInvisible.AccountsFixtures
  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisible.Groups.{Conversation, Membership}
  alias QuienEsMiAmigoInvisible.GroupsFixtures
  alias QuienEsMiAmigoInvisible.Repo

  import Ecto.Query

  defp assignments_of(group_id) do
    Repo.all(from c in Conversation, where: c.group_id == ^group_id and c.status == "active")
    |> Map.new(&{&1.giver_membership_id, &1.receiver_membership_id})
  end

  # Busca (con semillas crecientes) un sorteo con un miembro NO creador
  # dentro de un ciclo reciproco de dos.
  defp setup_with_two_cycle_member(creator) do
    Enum.reduce_while(1..60, nil, fn i, _ ->
      setup_ctx = GroupsFixtures.drawn_group(creator, 4, %{}, {i, i, i})

      assignments = assignments_of(setup_ctx.group.id)

      giver =
        Enum.find_value(Map.to_list(assignments), fn {g, r} ->
          if assignments[r] == g, do: g
        end)

      leaver = giver && Enum.find(setup_ctx.members, &(&1.membership.id == giver))

      if leaver do
        {:halt, {setup_ctx, leaver}}
      else
        {:cont, nil}
      end
    end)
  end

  # Busca un sorteo donde `member` (miembro NO creador) puede abandonar:
  # no está en un ciclo reciproco.
  defp leaveable_member(creator) do
    Enum.reduce_while(1..60, nil, fn i, _ ->
      setup_ctx = GroupsFixtures.drawn_group(creator, 4, %{}, {i, i, i})

      assignments = assignments_of(setup_ctx.group.id)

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

  defp valid_assignment?(group_id, exclusions) do
    assignments = assignments_of(group_id)
    givers = Map.keys(assignments)
    receivers = Map.values(assignments)

    Enum.sort(givers) == Enum.sort(receivers) and
      Enum.all?(assignments, fn {giver, receiver} ->
        giver != receiver and {giver, receiver} not in exclusions
      end)
  end

  describe "draw_readiness/2" do
    setup do
      creator = AccountsFixtures.user_fixture()
      %{creator: creator, setup: GroupsFixtures.group_with_members(creator, 3)}
    end

    test "ok cuando todos aceptaron", %{setup: setup} do
      {:ok, readiness} = Groups.draw_readiness(scope(setup.creator.user), setup.group.id)
      assert readiness.can_draw
      assert readiness.reason == nil
      assert readiness.accepted_count == 3
    end

    test "con mas de 50 bloqueos informa imposibilidad sin calcular pistas", %{creator: creator} do
      setup = GroupsFixtures.group_with_members(creator, 9)
      creator_m = GroupsFixtures.membership_of!(setup.group, creator.email)

      Enum.each(setup.members, fn member ->
        GroupsFixtures.exclusion_fixture(setup.group, creator, creator_m, member.membership)
      end)

      member_pairs =
        for a <- setup.members,
            b <- setup.members,
            a.membership.id != b.membership.id,
            do: {a.membership, b.membership}

      member_pairs
      |> Enum.take(43)
      |> Enum.each(fn {a, b} ->
        GroupsFixtures.exclusion_fixture(setup.group, creator, a, b)
      end)

      {:ok, readiness} = Groups.draw_readiness(scope(creator), setup.group.id)

      assert readiness.can_draw == false
      assert readiness.reason == :draw_infeasible
      assert readiness.hint_exclusion_ids == []

      assert {:error, :draw_infeasible} = Groups.draw_group(scope(creator), setup.group.id)
    end

    test "rechaza si quedan pendientes", %{setup: setup} do
      GroupsFixtures.invite_member(setup.group, "sergio@example.com")

      {:ok, readiness} = Groups.draw_readiness(scope(setup.creator.user), setup.group.id)
      refute readiness.can_draw
      assert readiness.reason == :pending_invites
      assert readiness.pending_count == 1
    end

    test "rechaza con menos de 3 aceptados", %{creator: creator} do
      group = GroupsFixtures.group_fixture(creator)

      {:ok, readiness} = Groups.draw_readiness(scope(creator), group.id)
      assert readiness.reason == :min_members
      assert readiness.accepted_count == 1
    end

    test "imposible por bloqueos devuelve pista accionable sin revelar mapa", %{
      creator: creator
    } do
      setup = GroupsFixtures.group_with_members(creator, 4)
      creator_m = GroupsFixtures.membership_of!(setup.group, creator.email)

      exclusions =
        Enum.map(setup.members, fn member ->
          GroupsFixtures.exclusion_fixture(setup.group, creator, creator_m, member.membership)
        end)

      {:ok, readiness} = Groups.draw_readiness(scope(creator), setup.group.id)

      assert readiness.can_draw == false
      assert readiness.reason == :draw_infeasible
      assert length(readiness.hint_exclusion_ids) == 3
      assert MapSet.new(readiness.hint_exclusion_ids) == MapSet.new(Enum.map(exclusions, & &1.id))

      assert {:error, :draw_infeasible} = Groups.draw_group(scope(creator), setup.group.id)
    end

    test "requiere creador y grupo sorteado informa de ello", %{setup: setup} do
      member = hd(setup.members)
      assert {:error, :not_found} = Groups.draw_readiness(scope(member.user), setup.group.id)

      :rand.seed(:exsss, {5, 5, 5})
      {:ok, drawn} = Groups.draw_group(scope(setup.creator.user), setup.group.id)
      {:ok, readiness} = Groups.draw_readiness(scope(setup.creator.user), drawn.id)
      assert readiness.reason == :already_drawn
      refute readiness.can_draw
    end
  end

  describe "draw_group/2" do
    setup do
      creator = AccountsFixtures.user_fixture()
      %{creator: creator, setup: GroupsFixtures.group_with_members(creator, 4)}
    end

    test "sorteo clasico: derangement valido, conversaciones y notificaciones", %{
      setup: setup
    } do
      {:ok, drawn} = Groups.draw_group(scope(setup.creator.user), setup.group.id)

      assert drawn.status == "sorteado"
      assert drawn.drawn_at

      assignments = assignments_of(drawn.id)
      assert map_size(assignments) == 4
      assert valid_assignment?(drawn.id, [])

      system =
        Repo.all(
          from m in QuienEsMiAmigoInvisible.Groups.Message,
            where: m.role == "system" and like(m.body, "%Sorteo hecho%")
        )

      # Los chats empiezan vacíos: ya no hay píldora "¡Sorteo hecho!".
      assert system == []

      drawn_notifications = GroupsFixtures.notifications_of(drawn.id, "drawn")
      assert length(drawn_notifications) == 4
      assert Enum.all?(drawn_notifications, &is_nil(&1.delivered_at))
    end

    test "respeta los bloqueos direccionales", %{setup: setup, creator: creator} do
      [a, b | _] = setup.members

      pairs = [
        GroupsFixtures.exclusion_fixture(setup.group, creator, a.membership, b.membership),
        GroupsFixtures.exclusion_fixture(setup.group, creator, b.membership, a.membership)
      ]

      :rand.seed(:exsss, {9, 9, 9})
      {:ok, drawn} = Groups.draw_group(scope(creator), setup.group.id)

      exclusions = Enum.map(pairs, &{&1.giver_membership_id, &1.receiver_membership_id})
      assert valid_assignment?(drawn.id, exclusions)
    end

    test "imposible por bloqueos: error accionable sin sorteo parcial", %{
      setup: setup,
      creator: creator
    } do
      creator_m = GroupsFixtures.membership_of!(setup.group, creator.email)

      Enum.each(setup.members, fn member ->
        GroupsFixtures.exclusion_fixture(setup.group, creator, member.membership, creator_m)
      end)

      assert {:error, :draw_infeasible} = Groups.draw_group(scope(creator), setup.group.id)

      group = Repo.reload!(setup.group)
      assert group.status == "invitando"
      assert GroupsFixtures.active_conversations(group.id) == []
      assert GroupsFixtures.notifications_of(group.id, "drawn") == []
    end

    test "bloquea con menos de 3 o con pendientes", %{setup: setup, creator: creator} do
      GroupsFixtures.invite_member(setup.group, "sergio@example.com")
      assert {:error, :pending_invites} = Groups.draw_group(scope(creator), setup.group.id)

      duo = AccountsFixtures.user_fixture()
      small = GroupsFixtures.group_with_members(duo, 2)
      assert {:error, :min_members} = Groups.draw_group(scope(duo), small.group.id)
    end

    test "doble sorteo es idempotente: segundo intento falla sin duplicar", %{setup: setup} do
      :rand.seed(:exsss, {2, 2, 2})
      {:ok, drawn} = Groups.draw_group(scope(setup.creator.user), setup.group.id)

      assert {:error, :already_drawn} =
               Groups.draw_group(scope(setup.creator.user), setup.group.id)

      assert map_size(assignments_of(drawn.id)) == 4
      assert length(GroupsFixtures.notifications_of(drawn.id, "drawn")) == 4
    end

    test "solo el creador sortea", %{setup: setup} do
      member = hd(setup.members)
      assert {:error, :only_creator} = Groups.draw_group(scope(member.user), setup.group.id)
    end

    test "post-sorteo no se puede invitar ni modificar bloqueos", %{setup: setup} do
      {:ok, drawn} = Groups.draw_group(scope(setup.creator.user), setup.group.id)

      assert {:error, :already_drawn} =
               Groups.invite(scope(setup.creator.user), drawn.id, ["nueva@example.com"])

      [a, b | _] = setup.members

      assert {:error, :already_drawn} =
               Groups.add_exclusion(scope(setup.creator.user), drawn.id, %{
                 giver_membership_id: a.membership.id,
                 receiver_membership_id: b.membership.id
               })
    end
  end

  describe "draw_group/2 modalidad ciega" do
    setup do
      creator = AccountsFixtures.user_fixture()
      %{creator: creator, setup: GroupsFixtures.group_with_members(creator, 4, %{mode: "ciega"})}
    end

    test "asigna colores unicos y cada uno ve solo el suyo y el destino", %{
      setup: setup,
      creator: creator
    } do
      {:ok, drawn} = Groups.draw_group(scope(creator), setup.group.id)

      memberships =
        Repo.all(
          from m in Membership,
            join: u in QuienEsMiAmigoInvisible.Accounts.User,
            on: u.id == m.user_id,
            where: m.group_id == ^drawn.id and m.status == "aceptada",
            select: {m.id, m.secret_color, u.name}
        )

      colors = Enum.map(memberships, &elem(&1, 1))
      assert length(Enum.uniq(colors)) == 4

      Enum.each(memberships, fn {_id, _color, name} ->
        assert is_binary(name)
      end)

      Enum.each(setup.members, fn member ->
        {:ok, view} = Groups.get_group_view(scope(member.user), drawn.id)

        own = view.me.secret_color
        assert own != nil
        assert own in colors

        giving = Enum.find(view.conversations, &(&1.side == :giving))
        assert giving.label != nil
        assert giving.label in colors
        assert giving.label != own

        receiving = Enum.find(view.conversations, &(&1.side == :receiving))
        assert receiving.label == nil
      end)
    end

    test "los colores salen en el idioma del grupo", %{setup: setup, creator: creator} do
      setup.group |> Ecto.Changeset.change(locale: "en") |> Repo.update!()

      {:ok, drawn} = Groups.draw_group(scope(creator), setup.group.id)

      english = ~w(Red Blue Green Yellow Orange Purple Pink Turquoise Brown Magenta Gray White)

      Repo.all(from m in Membership, where: m.group_id == ^drawn.id, select: m.secret_color)
      |> Enum.each(fn color ->
        [word | _] = String.split(color)
        assert word in english
      end)
    end

    test "el mapa color↔persona no viaja a nadie (test de fuga)", %{
      setup: setup,
      creator: creator
    } do
      {:ok, drawn} = Groups.draw_group(scope(creator), setup.group.id)

      {:ok, view} = Groups.get_group_view(scope(creator), setup.group.id)
      assert view.me.secret_color != nil

      destination = giving_label(view)
      view_html = inspect(view)

      Repo.all(
        from m in Membership,
          where: m.group_id == ^drawn.id and m.user_id != ^creator.id,
          select: m.secret_color
      )
      |> Enum.each(fn color ->
        assert color != nil

        unless color == destination do
          refute String.contains?(view_html, color)
        end
      end)

      member = hd(setup.members)
      {:ok, view} = Groups.get_group_view(scope(member.user), setup.group.id)

      member_own = view.me.secret_color
      member_destination = giving_label(view)
      view_html = inspect(view)

      Repo.all(
        from m in Membership,
          where: m.group_id == ^drawn.id and m.user_id != ^member.user.id,
          select: m.secret_color
      )
      |> Enum.each(fn color ->
        unless color in [member_own, member_destination] do
          refute String.contains?(view_html, color)
        end
      end)
    end
  end

  describe "reparación de cadena (SPEC 7)" do
    setup do
      creator = AccountsFixtures.user_fixture()
      %{creator: creator, setup: GroupsFixtures.drawn_group(creator, 5)}
    end

    test "abandono reasigna solo el eslabon roto", %{creator: creator} do
      setup = GroupsFixtures.drawn_group(creator, 5)

      before_assignments = assignments_of(setup.group.id)

      leaver =
        Enum.find(setup.members, fn member ->
          before_assignments[before_assignments[member.membership.id]] != member.membership.id
        end)

      {:ok, %{status: "salido"}} = Groups.leave_group(scope(leaver.user), setup.group.id)

      after_assignments = assignments_of(setup.group.id)

      giver_of_leaver =
        Enum.find_value(before_assignments, fn {giver, receiver} ->
          if receiver == leaver.membership.id, do: giver
        end)

      leaver_target = before_assignments[leaver.membership.id]

      assert map_size(after_assignments) == 4
      assert after_assignments[giver_of_leaver] == leaver_target

      Enum.each(before_assignments, fn {giver, receiver} ->
        unless giver == leaver.membership.id or giver == giver_of_leaver do
          assert after_assignments[giver] == receiver
        end
      end)

      closed =
        Repo.all(
          from c in Conversation,
            where: c.group_id == ^setup.group.id and c.status == "closed"
        )

      assert length(closed) == 2
      assert Enum.all?(closed, &(&1.closed_reason == "abandono"))

      giver_membership = Repo.get!(Membership, giver_of_leaver)
      giver_user = Repo.get!(QuienEsMiAmigoInvisible.Accounts.User, giver_membership.user_id)
      new_conversation = GroupsFixtures.conversation_of!(giver_of_leaver)

      {:ok, conversation} = Groups.get_conversation(scope(giver_user), new_conversation.id)

      assert conversation.status == "active"

      reassigned = GroupsFixtures.notifications_of(setup.group.id, "reassigned")
      assert length(reassigned) == 2
    end

    test "el salido pierde acceso al grupo y a sus chats", %{setup: setup} do
      leaver = hd(setup.members)

      giving_conversation = GroupsFixtures.conversation_of!(leaver.membership.id)

      {:ok, _} = Groups.leave_group(scope(leaver.user), setup.group.id)

      assert {:error, :not_found} = Groups.get_group_view(scope(leaver.user), setup.group.id)

      assert {:error, :not_found} =
               Groups.get_conversation(scope(leaver.user), giving_conversation.id)

      assert {:error, :not_found} = Groups.subscribe(scope(leaver.user), setup.group.id)
    end

    test "3→2 exige confirmacion extra", %{creator: creator} do
      setup = GroupsFixtures.drawn_group(creator, 3)
      leaver = hd(setup.members)

      assert {:error, :confirm_two_left} = Groups.leave_group(scope(leaver.user), setup.group.id)

      assert GroupsFixtures.active_conversations(setup.group.id) |> length() == 3
      assert GroupsFixtures.reload_membership(leaver.membership.id).status == "aceptada"

      {:ok, %{status: "salido"}} =
        Groups.leave_group(scope(leaver.user), setup.group.id, confirm_two_left: true)

      assert map_size(assignments_of(setup.group.id)) == 2
    end

    test "ciclo reciproco no tiene reparacion y no cambia nada", %{creator: creator} do
      {setup, leaver} = setup_with_two_cycle_member(creator)

      before = assignments_of(setup.group.id)

      result = Groups.leave_group(scope(leaver.user), setup.group.id)
      assert {:error, :reciprocal_cycle} = result

      assert assignments_of(setup.group.id) == before
      assert GroupsFixtures.reload_membership(leaver.membership.id).status == "aceptada"
    end

    test "el creador no puede salir sin transferir la corona", %{setup: setup} do
      assert {:error, :creator_must_transfer} =
               Groups.leave_group(scope(setup.creator.user), setup.group.id)
    end

    test "tras transferir, el antiguo creador puede salir con reparacion", %{creator: creator} do
      {setup, _} = leaveable_member(creator)
      heir = hd(setup.members)

      {:ok, _} =
        Groups.transfer_creator(scope(creator), setup.group.id, heir.membership.id)

      before = assignments_of(setup.group.id)

      {:ok, %{status: "salido"}} =
        Groups.leave_group(scope(creator), setup.group.id)

      after_assignments = assignments_of(setup.group.id)
      assert map_size(after_assignments) == map_size(before) - 1
    end

    test "expulsion post-sorteo del creador repara igual y avisa por PubSub", %{
      setup: setup,
      creator: creator
    } do
      member = hd(setup.members)
      :ok = Groups.subscribe(scope(member.user), setup.group.id)

      before = assignments_of(setup.group.id)
      leaver = Enum.at(setup.members, 1)

      {:ok, %{status: "expulsada"}} =
        Groups.remove_member(scope(creator), setup.group.id, leaver.membership.id)

      assert map_size(assignments_of(setup.group.id)) == map_size(before) - 1

      assert_received {:groups, :access_revoked, group_id, %{membership_id: membership_id}}
      assert group_id == setup.group.id
      assert membership_id == leaver.membership.id
    end

    test "de 3 a 2 exige confirmacion y de 2 a 1 esta vedado", %{creator: creator} do
      setup = GroupsFixtures.drawn_group(creator, 3)
      [first | _] = setup.members

      assert {:error, :confirm_two_left} = Groups.leave_group(scope(first.user), setup.group.id)

      {:ok, _} = Groups.leave_group(scope(first.user), setup.group.id, confirm_two_left: true)

      assignments = assignments_of(setup.group.id)
      assert map_size(assignments) == 2

      {giver, _receiver} = Enum.at(Map.to_list(assignments), 0)
      remaining_membership = Repo.get!(Membership, giver)
      remaining = Enum.find(setup.members ++ [setup.creator], &(&1.membership.id == giver))

      if remaining_membership.user_id != creator.id do
        assert {:error, :reciprocal_cycle} =
                 Groups.leave_group(scope(remaining.user), setup.group.id)
      else
        assert {:error, :creator_must_transfer} =
                 Groups.leave_group(scope(remaining.user), setup.group.id)
      end
    end
  end

  describe "grupo archivado tras el sorteo" do
    test "los chats siguen legibles pero no se puede abandonar" do
      creator = AccountsFixtures.user_fixture()
      setup = GroupsFixtures.drawn_group(creator, 4, %{wishlist_enabled: true})
      member = hd(setup.members)

      {:ok, _} = Groups.archive_group(scope(creator), setup.group.id)

      {:ok, view} = Groups.get_group_view(scope(member.user), setup.group.id)
      assert view.group.archived? == true
      assert length(view.conversations) == 2

      assert {:error, :group_archived} = Groups.leave_group(scope(member.user), setup.group.id)
    end
  end

  defp scope(user), do: QuienEsMiAmigoInvisible.Accounts.Scope.for_user(user)

  defp giving_label(view) do
    case Enum.find(view.conversations, &(&1.side == :giving)) do
      %{label: label} -> label
      nil -> nil
    end
  end
end
