defmodule QuienEsMiAmigoInvisible.GroupsNotificationsTest do
  @moduledoc """
  Tests del outbox `Groups.Notification` (SPEC sección 11): encolado
  transaccional, dedup keys únicas, recordatorios idempotentes y helpers
  para el worker de email. El dominio nunca envía email directamente.
  """

  use QuienEsMiAmigoInvisible.DataCase, async: true

  alias QuienEsMiAmigoInvisible.AccountsFixtures
  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisible.Groups.Notification
  alias QuienEsMiAmigoInvisible.GroupsFixtures
  alias QuienEsMiAmigoInvisible.Repo

  import Ecto.Query

  describe "encolado en mutaciones" do
    test "invitacion encola una notificacion con dedup unico" do
      creator = AccountsFixtures.user_fixture()
      group = GroupsFixtures.group_fixture(creator)

      {:ok, _} = Groups.invite(scope(creator), group.id, ["ana@example.com"])

      assert [%Notification{kind: "invitation", delivered_at: nil, attempts: 0}] =
               GroupsFixtures.notifications_of(group.id, "invitation")

      notification = hd(GroupsFixtures.notifications_of(group.id, "invitation"))
      assert notification.payload["group_name"] == group.name
      assert notification.payload["inviter_name"] == creator.name
    end

    test "sorteo encola drawn por miembro con dedup estable" do
      creator = AccountsFixtures.user_fixture()
      setup = GroupsFixtures.group_with_members(creator, 3)

      {:ok, drawn} = Groups.draw_group(scope(creator), setup.group.id)

      notifications = GroupsFixtures.notifications_of(drawn.id, "drawn")
      assert length(notifications) == 3
      assert Enum.uniq(Enum.map(notifications, & &1.dedup_key)) |> length() == 3
    end

    test "reparacion encola reassigned a los dos afectados" do
      creator = AccountsFixtures.user_fixture()

      {setup, leaver} =
        Enum.reduce_while(1..60, nil, fn i, _ ->
          setup_ctx = GroupsFixtures.drawn_group(creator, 4, %{}, {i, i, i})

          assignments =
            GroupsFixtures.active_conversations(setup_ctx.group.id)
            |> Map.new(&{&1.giver_membership_id, &1.receiver_membership_id})

          leaver =
            Enum.find(setup_ctx.members, fn member ->
              assignments[assignments[member.membership.id]] != member.membership.id
            end)

          if leaver, do: {:halt, {setup_ctx, leaver}}, else: {:cont, nil}
        end)

      {:ok, _} = Groups.leave_group(scope(leaver.user), setup.group.id)

      reassigned = GroupsFixtures.notifications_of(setup.group.id, "reassigned")
      assert length(reassigned) == 2
      assert Enum.all?(reassigned, &(&1.payload["group_name"] == setup.group.name))
    end

    test "el payload no contiene secretos de terceros" do
      creator = AccountsFixtures.user_fixture()
      setup = GroupsFixtures.drawn_group(creator, 3, %{mode: "ciega", wishlist_enabled: true})

      {:ok, _} =
        Groups.update_wishlist(scope(hd(setup.members).user), setup.group.id, %{
          wishlist: "secreto de wishlist"
        })

      notifications = GroupsFixtures.notifications_of(setup.group.id)
      refute inspect(notifications) |> String.contains?("secreto de wishlist")

      colors =
        Repo.all(
          from m in QuienEsMiAmigoInvisible.Groups.Membership,
            where: m.group_id == ^setup.group.id,
            select: m.secret_color
        )

      refute inspect(notifications) |> String.contains?(Enum.find(colors, &(&1 != nil)))
    end
  end

  describe "enqueue_exchange_reminders/1" do
    test "encola same_day y three_days por miembro, idempotente" do
      creator = AccountsFixtures.user_fixture()
      today = Date.utc_today()

      setup =
        GroupsFixtures.drawn_group(creator, 3,
          date_enabled: true,
          exchange_date: Date.add(today, 3)
        )

      {:ok, 3} = Groups.enqueue_exchange_reminders(today)
      {:ok, 0} = Groups.enqueue_exchange_reminders(today)

      reminders = GroupsFixtures.notifications_of(setup.group.id, "reminder")
      assert length(reminders) == 3
      assert Enum.all?(reminders, &(&1.payload["phase"] == "three_days"))
      assert Enum.all?(reminders, &(&1.attempts == 0))

      same_day = Date.add(today, 3)
      {:ok, 3} = Groups.enqueue_exchange_reminders(same_day)
      reminders = GroupsFixtures.notifications_of(setup.group.id, "reminder")
      assert length(reminders) == 6
      assert Enum.any?(reminders, &(&1.payload["phase"] == "same_day"))
    end

    test "grupos sin fecha, cancelados, invitando o archivados no generan recordatorio" do
      creator = AccountsFixtures.user_fixture()
      today = Date.utc_today()

      GroupsFixtures.drawn_group(creator, 3)
      GroupsFixtures.group_fixture(creator, %{date_enabled: true, exchange_date: today})

      cancelled_setup =
        GroupsFixtures.group_with_members(creator, 3, %{
          date_enabled: true,
          exchange_date: today
        })

      {:ok, _} = Groups.cancel_group(scope(creator), cancelled_setup.group.id)

      archived_setup =
        GroupsFixtures.drawn_group(creator, 3,
          date_enabled: true,
          exchange_date: Date.add(today, 3)
        )

      {:ok, _} = Groups.archive_group(scope(creator), archived_setup.group.id)

      {:ok, 0} = Groups.enqueue_exchange_reminders(today)
    end

    test "cambiar la fecha permite un nuevo recordatorio (dedup por fecha)" do
      creator = AccountsFixtures.user_fixture()
      today = Date.utc_today()

      setup =
        GroupsFixtures.drawn_group(creator, 3,
          date_enabled: true,
          exchange_date: Date.add(today, 3)
        )

      {:ok, 3} = Groups.enqueue_exchange_reminders(today)

      {:ok, _} =
        Groups.update_group(scope(creator), setup.group.id, %{
          exchange_date: Date.add(today, 10)
        })

      {:ok, 3} = Groups.enqueue_exchange_reminders(Date.add(today, 7))
      reminders = GroupsFixtures.notifications_of(setup.group.id, "reminder")
      assert length(reminders) == 6
    end
  end

  defp scope(user), do: QuienEsMiAmigoInvisible.Accounts.Scope.for_user(user)
end
