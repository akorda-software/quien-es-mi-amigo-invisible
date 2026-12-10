defmodule QuienEsMiAmigoInvisible.GroupsConcurrencyTest do
  @moduledoc """
  Tests de atomicidad, constraints de base de datos e idempotencia bajo
  carreras de eventos (SPEC sección 14).

  Nota sobre el sandbox: `Ecto.Adapters.SQL.Sandbox` obliga a compartir
  una única conexión entre procesos, así que la concurrencia *real* entre
  conexiones no es reproducible aquí. Lo que sí se ejercita:

    * La serialización lógica por `SELECT ... FOR UPDATE` del grupo: dos
      sorteos concurrentes (mismo grupo) producen exactamente un ganador
      y un `{:error, :already_drawn}`.
    * Los constraints parciales/compuestos de la migración como última
      línea de defensa (inserciones directas prohibidas).
    * Rollbacks completos cuando una mutación falla a mitad.
  """

  use QuienEsMiAmigoInvisible.DataCase, async: false

  alias QuienEsMiAmigoInvisible.AccountsFixtures
  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisible.Groups.{Conversation, Exclusion, Membership}
  alias QuienEsMiAmigoInvisible.GroupsFixtures
  alias QuienEsMiAmigoInvisible.Repo

  import Ecto.Query

  describe "carrera de sorteos" do
    test "dos procesos que sortean a la vez: exactamente uno gana" do
      creator = AccountsFixtures.user_fixture()
      setup = GroupsFixtures.group_with_members(creator, 4)
      creator_scope = scope(creator)

      tasks =
        for _ <- 1..2 do
          Task.async(fn ->
            Groups.draw_group(creator_scope, setup.group.id)
          end)
        end

      results = Task.await_many(tasks, 10_000)

      winners = Enum.count(results, &match?({:ok, _}, &1))
      losers = Enum.count(results, &match?({:error, :already_drawn}, &1))

      assert winners == 1
      assert losers == 1

      active = GroupsFixtures.active_conversations(setup.group.id)
      assert length(active) == 4

      drawn = Repo.reload!(setup.group)
      assert drawn.status == "sorteado"
    end

    test "doble clic secuencial no duplica conversaciones ni notificaciones" do
      creator = AccountsFixtures.user_fixture()
      setup = GroupsFixtures.group_with_members(creator, 3)
      creator_scope = scope(creator)

      {:ok, _} = Groups.draw_group(creator_scope, setup.group.id)
      {:error, :already_drawn} = Groups.draw_group(creator_scope, setup.group.id)

      assert length(GroupsFixtures.active_conversations(setup.group.id)) == 3
      assert length(GroupsFixtures.notifications_of(setup.group.id, "drawn")) == 3
    end
  end

  describe "rollback completo de mutaciones" do
    test "invitacion con email invalido no deja memberships ni notificaciones" do
      creator = AccountsFixtures.user_fixture()
      group = GroupsFixtures.group_fixture(creator)

      assert {:error, %{invalid_emails: ["roto"]}} =
               Groups.invite(scope(creator), group.id, ["ana@example.com", "roto"])

      assert Repo.aggregate(from(m in Membership, where: m.group_id == ^group.id), :count) == 1
      assert GroupsFixtures.notifications_of(group.id) == []
    end

    test "reparacion con ciclo reciproco no toca conversaciones ni notificaciones" do
      creator = AccountsFixtures.user_fixture()

      {setup, leaver} = two_cycle_setup(creator)

      active_before = GroupsFixtures.active_conversations(setup.group.id)

      assert {:error, :reciprocal_cycle} =
               Groups.leave_group(scope(leaver.user), setup.group.id)

      assert GroupsFixtures.active_conversations(setup.group.id) == active_before
      assert GroupsFixtures.notifications_of(setup.group.id, "reassigned") == []
      assert GroupsFixtures.reload_membership(leaver.membership.id).status == "aceptada"
    end

    test "abandono sin confirmar 3→2 no cierra conversaciones" do
      creator = AccountsFixtures.user_fixture()
      setup = GroupsFixtures.drawn_group(creator, 3)

      active_before = GroupsFixtures.active_conversations(setup.group.id)

      assert {:error, :confirm_two_left} =
               Groups.leave_group(scope(hd(setup.members).user), setup.group.id)

      assert GroupsFixtures.active_conversations(setup.group.id) == active_before
      assert Repo.reload!(setup.group).status == "sorteado"
    end
  end

  describe "constraints de base de datos (ultima linea de defensa)" do
    setup do
      creator = AccountsFixtures.user_fixture()
      setup = GroupsFixtures.drawn_group(creator, 4)
      %{setup: setup}
    end

    test "un giver no puede tener dos conversaciones activas (indice parcial)", %{setup: setup} do
      active = GroupsFixtures.active_conversations(setup.group.id)
      [first | rest] = active

      involved = MapSet.new([first.giver_membership_id, first.receiver_membership_id])

      other_receiver =
        Enum.find(rest, fn conversation ->
          conversation.receiver_membership_id not in involved
        end).receiver_membership_id

      assert_raise Ecto.ConstraintError, ~r/conversations_one_active/, fn ->
        %Conversation{}
        |> Ecto.Changeset.change(%{
          group_id: setup.group.id,
          giver_membership_id: first.giver_membership_id,
          receiver_membership_id: other_receiver
        })
        |> Repo.insert!()
      end
    end

    test "una conversacion A→A la rechaza el CHECK", %{setup: setup} do
      membership = hd(setup.members).membership

      assert_raise Ecto.ConstraintError, ~r/conversations_no_self/, fn ->
        %Conversation{}
        |> Ecto.Changeset.change(%{
          group_id: setup.group.id,
          giver_membership_id: membership.id,
          receiver_membership_id: membership.id
        })
        |> Repo.insert!()
      end
    end

    test "una exclusion A→A la rechaza el CHECK", %{setup: setup} do
      membership = hd(setup.members).membership

      assert_raise Ecto.ConstraintError, ~r/exclusions_no_self/, fn ->
        %Exclusion{}
        |> Ecto.Changeset.change(%{
          group_id: setup.group.id,
          giver_membership_id: membership.id,
          receiver_membership_id: membership.id
        })
        |> Repo.insert!()
      end
    end

    test "mismos del grupo en FKs compuestos de conversaciones", %{setup: setup} do
      other_creator = AccountsFixtures.user_fixture()
      other_setup = GroupsFixtures.group_with_members(other_creator, 3)
      other_membership = hd(other_setup.members).membership
      membership = hd(setup.members).membership

      assert_raise Ecto.ConstraintError, ~r/conversations_.*_fkey/, fn ->
        %Conversation{}
        |> Ecto.Changeset.change(%{
          group_id: setup.group.id,
          giver_membership_id: membership.id,
          receiver_membership_id: other_membership.id,
          status: "closed"
        })
        |> Repo.insert!()
      end
    end

    test "emails de membresia unicos por grupo (citext)", %{setup: setup} do
      membership = hd(setup.members).membership

      assert_raise Ecto.ConstraintError, ~r/memberships_group_id_email/, fn ->
        %Membership{}
        |> Ecto.Changeset.change(%{
          group_id: setup.group.id,
          email: String.upcase(membership.email),
          status: "pendiente"
        })
        |> Repo.insert!()
      end
    end

    test "un solo user_id por grupo (indice unico parcial)", %{setup: setup} do
      membership = hd(setup.members).membership

      assert_raise Ecto.ConstraintError, ~r/memberships_group_id_user_id_index/, fn ->
        %Membership{}
        |> Ecto.Changeset.change(%{
          group_id: setup.group.id,
          email: "duplicado-#{System.unique_integer([:positive])}@example.com",
          status: "aceptada",
          user_id: membership.user_id,
          joined_at: DateTime.utc_now(:second)
        })
        |> Repo.insert!()
      end
    end
  end

  # Regresion P1: `respond_invitation` debe recargar la membresia por id
  # DENTRO del lock del grupo. La lectura pre-lock queda rancia si una
  # mutacion concurrente (aqui, una expulsion) hace commit mientras la
  # aceptacion espera el `FOR UPDATE`; usar el struct rancio resucitaria
  # la membresia expulsada.
  #
  # Concurrencia real: sandbox "unboxed" (`start_owner!`/`checkout` con
  # `sandbox: false`, commits de verdad), sincronizacion por handshake de
  # telemetria (la lectura pre-lock de la membresia) y `pg_blocking_pids`
  # para confirmar el bloqueo — sin sleeps.
  describe "aceptacion vs expulsion concurrente (conexiones reales)" do
    test "aceptar una invitacion expulsada mientras espera el lock devuelve invalid_status" do
      parent = self()

      owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, sandbox: false)
      Ecto.Adapters.SQL.Sandbox.allow(Repo, owner, self())

      creator = AccountsFixtures.user_fixture()
      group = GroupsFixtures.group_fixture(creator)

      invited_email = "concurrente-#{System.unique_integer([:positive])}@example.com"
      membership = GroupsFixtures.invite_member(group, invited_email)
      invitee = AccountsFixtures.user_fixture(email: invited_email)

      # Limpieza SOLO de los ids propios: el creador arrastra en cascada
      # grupo → membresías → notificaciones; la cuenta invitada es suya.
      on_exit(fn ->
        cleanup_owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, sandbox: false)
        Ecto.Adapters.SQL.Sandbox.allow(Repo, cleanup_owner, self())

        try do
          Repo.delete_all(
            from(u in QuienEsMiAmigoInvisible.Accounts.User, where: u.id == ^invitee.id)
          )

          Repo.delete_all(
            from(u in QuienEsMiAmigoInvisible.Accounts.User, where: u.id == ^creator.id)
          )
        after
          Ecto.Adapters.SQL.Sandbox.stop_owner(cleanup_owner)
          Ecto.Adapters.SQL.Sandbox.stop_owner(owner)
        end
      end)

      # Expulsor: toma el lock del grupo, marca la invitación expulsada
      # (SIN commit) y espera la orden para soltar.
      expeller =
        Task.async(fn ->
          in_real_db_connection(fn ->
            {:ok, _} =
              Repo.transaction(fn ->
                Repo.query!("SELECT id FROM groups WHERE id = $1 FOR UPDATE", [
                  Ecto.UUID.dump!(group.id)
                ])

                Repo.query!("UPDATE memberships SET status = 'expulsada' WHERE id = $1", [
                  Ecto.UUID.dump!(membership.id)
                ])

                send(parent, {:expeller_locked, backend_pid()})

                receive do
                  :commit_expulsion -> :ok
                end
              end)

            send(parent, :expeller_committed)
          end)
        end)

      assert_receive {:expeller_locked, expeller_backend}, 5_000

      # Sonda de telemetría (adjuntada DESPUÉS de las queries del expulsor):
      # avisa cuando la aceptación completó su SELECT pre-lock de la
      # membresía — la lectura que queda rancia.
      probe = attach_membership_read_probe()

      accepter =
        Task.async(fn ->
          in_real_db_connection(fn ->
            send(parent, {:accepter_started, backend_pid()})

            result =
              Groups.respond_invitation(
                QuienEsMiAmigoInvisible.Accounts.Scope.for_user(invitee),
                membership.id,
                :accept
              )

            send(parent, {:accepter_result, result})
          end)
        end)

      assert_receive {:accepter_started, accepter_backend}, 5_000
      assert_receive :membership_read, 5_000

      # Con la lectura hecha y el lock del expulsor en pie, la aceptación
      # debe estar bloqueada en el FOR UPDATE del grupo.
      assert_blocked_by(accepter_backend, expeller_backend)

      # El commit de la expulsión libera el lock; la aceptación despierta
      # y debe recargar (expulsada) en vez de usar la lectura rancia.
      send(expeller.pid, :commit_expulsion)

      assert_receive :expeller_committed, 5_000
      assert_receive {:accepter_result, result}, 5_000
      assert result == {:error, :invalid_status}

      Task.await(expeller, 5_000)
      Task.await(accepter, 5_000)

      :telemetry.detach(probe)

      reloaded = Repo.reload!(membership)
      assert reloaded.status == "expulsada"
      assert reloaded.user_id == nil
      assert reloaded.joined_at == nil

      assert Repo.reload!(group).status == "invitando"
    end
  end

  # Conexión real (sin transacción del sandbox) para tareas que deben
  # hacer commit de verdad y ejercitar locks entre conexiones.
  defp in_real_db_connection(fun) do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo, sandbox: false)

    try do
      fun.()
    after
      Ecto.Adapters.SQL.Sandbox.checkin(Repo)
    end
  end

  defp backend_pid do
    Repo.query!("SELECT pg_backend_pid()").rows |> hd() |> hd()
  end

  # Handshake determinista sin sleeps: cada intento es una query real a
  # pg_blocking_pids; la aceptación SIEMPRE acaba esperando al expulsor,
  # así que el bucle converge por latencia de BD, no por esperas fijas.
  defp assert_blocked_by(backend_pid, blocker_pid, attempts \\ 200)

  defp assert_blocked_by(_backend_pid, _blocker_pid, 0) do
    flunk("la aceptación nunca quedó bloqueada por la expulsión")
  end

  defp assert_blocked_by(backend_pid, blocker_pid, attempts) do
    blockers = Repo.query!("SELECT pg_blocking_pids($1)", [backend_pid]).rows |> hd() |> hd()

    if blocker_pid in blockers do
      :ok
    else
      assert_blocked_by(backend_pid, blocker_pid, attempts - 1)
    end
  end

  defp attach_membership_read_probe do
    handler_id = "membership-read-probe-#{System.unique_integer([:positive])}"
    parent = self()

    :telemetry.attach(
      handler_id,
      [:quien_es_mi_amigo_invisible, :repo, :query],
      fn _event, _measurements, meta, _config ->
        if meta[:source] == "memberships" do
          send(parent, :membership_read)
        end
      end,
      :ok
    )

    handler_id
  end

  defp scope(user), do: QuienEsMiAmigoInvisible.Accounts.Scope.for_user(user)

  defp two_cycle_setup(creator) do
    Enum.reduce_while(1..60, nil, fn i, _ ->
      setup_ctx = GroupsFixtures.drawn_group(creator, 4, %{}, {i, i, i})

      active = GroupsFixtures.active_conversations(setup_ctx.group.id)

      assignments =
        Map.new(active, &{&1.giver_membership_id, &1.receiver_membership_id})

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
end
