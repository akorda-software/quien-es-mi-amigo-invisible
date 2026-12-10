defmodule QuienEsMiAmigoInvisible.GroupsTest do
  use QuienEsMiAmigoInvisible.DataCase, async: true

  alias QuienEsMiAmigoInvisible.AccountsFixtures
  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisible.Groups.{Exclusion, Membership, Notification}
  alias QuienEsMiAmigoInvisible.GroupsFixtures
  alias QuienEsMiAmigoInvisible.Repo

  import Ecto.Query

  describe "create_group/2" do
    test "crea el grupo clasico y la membresia aceptada del creador" do
      user = AccountsFixtures.user_fixture()

      {:ok, %{group: group, membership: membership}} =
        Groups.create_group(scope(user), %{name: "Familia Navidad", mode: "clasica"})

      assert group.status == "invitando"
      assert group.mode == "clasica"
      assert group.creator_user_id == user.id

      assert membership.status == "aceptada"
      assert membership.email == user.email
      assert membership.user_id == user.id
    end

    test "requiere nombre y modalidad; valida longitud y modalidad" do
      user = AccountsFixtures.user_fixture()

      assert {:error, changeset} = Groups.create_group(scope(user), %{mode: "clasica"})
      assert changeset.errors[:name]

      assert {:error, changeset} =
               Groups.create_group(scope(user), %{name: "Fa", mode: "clasica"})

      assert changeset.errors[:name]

      assert {:error, changeset} =
               Groups.create_group(scope(user), %{name: "Familia", mode: "rara"})

      assert changeset.errors[:mode]
    end

    test "presupuesto solo con importe valido cuando esta activado" do
      user = AccountsFixtures.user_fixture()

      assert {:error, changeset} =
               Groups.create_group(scope(user), %{
                 name: "Grupo",
                 mode: "clasica",
                 budget_enabled: true
               })

      assert changeset.errors[:budget_amount]

      assert {:error, changeset} =
               Groups.create_group(scope(user), %{
                 name: "Grupo",
                 mode: "clasica",
                 budget_enabled: true,
                 budget_amount: Decimal.new("-3")
               })

      assert changeset.errors[:budget_amount]

      assert {:ok, _} =
               Groups.create_group(scope(user), %{
                 name: "Grupo",
                 mode: "clasica",
                 budget_enabled: true,
                 budget_amount: Decimal.new("30"),
                 date_enabled: true,
                 exchange_date: ~D[2026-12-24],
                 exchange_place: "casa abuela"
               })
    end

    test "recorta el nombre antes de validar longitud y limita lugar a 200" do
      user = AccountsFixtures.user_fixture()

      assert {:error, changeset} =
               Groups.create_group(scope(user), %{name: "  ab  ", mode: "clasica"})

      assert changeset.errors[:name]

      assert {:error, changeset} =
               Groups.create_group(scope(user), %{
                 name: "Grupo",
                 mode: "clasica",
                 date_enabled: true,
                 exchange_date: ~D[2026-12-24],
                 exchange_place: String.duplicate("a", 201)
               })

      assert changeset.errors[:exchange_place]

      assert {:ok, %{group: group}} =
               Groups.create_group(scope(user), %{name: "  Familia Navidad  ", mode: "clasica"})

      assert group.name == "Familia Navidad"
    end

    test "ids que no son uuid no crashean" do
      user = AccountsFixtures.user_fixture()

      assert {:error, :not_found} = Groups.get_group_view(scope(user), 12_345)
      assert {:error, :not_found} = Groups.get_conversation(scope(user), :oops)
      assert {:error, :invalid_id} = Groups.leave_group(scope(user), 12_345)
    end
  end

  describe "update_group/3" do
    setup do
      user = AccountsFixtures.user_fixture()
      %{user: user, group: GroupsFixtures.group_fixture(user)}
    end

    test "el creador edita nombre y opcionales en invitando", %{user: user, group: group} do
      {:ok, updated} =
        Groups.update_group(scope(user), group.id, %{
          name: "Nuevo nombre",
          budget_enabled: true,
          budget_amount: Decimal.new("25")
        })

      assert updated.name == "Nuevo nombre"
      assert updated.budget_amount == Decimal.new("25")
    end

    test "un miembro no creador no puede editar", %{group: group} do
      member = GroupsFixtures.add_member(group, "luisa@example.com")

      assert {:error, :only_creator} =
               Groups.update_group(scope(member.user), group.id, %{name: "Hackeado"})
    end

    test "la modalidad es inmutable: intentar cambiarla da error", %{user: user, group: group} do
      assert {:error, changeset} =
               Groups.update_group(scope(user), group.id, %{"mode" => "ciega"})

      assert changeset.errors[:mode]
      assert Repo.reload!(group).mode == "clasica"
    end

    test "nombre vacio o solo espacios se rechaza al editar", %{user: user, group: group} do
      assert {:error, changeset} = Groups.update_group(scope(user), group.id, %{name: ""})
      assert changeset.errors[:name]

      assert {:error, changeset} = Groups.update_group(scope(user), group.id, %{name: "  "})
      assert changeset.errors[:name]
    end

    test "post-sorteo solo se edita fecha/lugar y anuncia el cambio por chat", %{user: user} do
      setup =
        GroupsFixtures.drawn_group(user, 4, %{
          date_enabled: true,
          exchange_date: ~D[2026-12-24]
        })

      assert {:error, changeset} =
               Groups.update_group(scope(user), setup.group.id, %{name: "Otro nombre"})

      assert changeset.errors[:name]

      assert {:ok, updated} =
               Groups.update_group(scope(user), setup.group.id, %{
                 exchange_date: ~D[2026-12-25],
                 exchange_place: "casa nueva"
               })

      assert updated.exchange_date == ~D[2026-12-25]

      system =
        Repo.all(
          from m in QuienEsMiAmigoInvisible.Groups.Message,
            join: c in QuienEsMiAmigoInvisible.Groups.Conversation,
            on: c.id == m.conversation_id,
            where: c.group_id == ^updated.id and m.role == "system"
        )

      assert Enum.any?(system, &String.contains?(&1.body, "2026-12-25"))
    end

    test "grupo cancelado no es editable", %{user: user, group: group} do
      {:ok, _} = Groups.cancel_group(scope(user), group.id)

      assert {:error, :group_cancelled} =
               Groups.update_group(scope(user), group.id, %{name: "X"})
    end
  end

  describe "invite/4" do
    setup do
      user = AccountsFixtures.user_fixture()
      %{user: user, group: GroupsFixtures.group_fixture(user)}
    end

    test "crea invitaciones pendientes y notificaciones en el outbox", %{
      user: user,
      group: group
    } do
      {:ok, result} =
        Groups.invite(scope(user), group.id, ["ana@example.com", "Bruno@Example.com "])

      assert length(result.invited) == 2
      assert Enum.map(result.invited, & &1.email) == ["ana@example.com", "bruno@example.com"]
      assert Enum.all?(result.invited, &(&1.status == "pendiente"))

      assert [%Notification{kind: "invitation"}, %Notification{kind: "invitation"}] =
               GroupsFixtures.notifications_of(group.id, "invitation")
    end

    test "con cuenta o sin ella, todos reciben email; con cuenta además la ven en su panel", %{
      user: user,
      group: group
    } do
      invitee = AccountsFixtures.user_fixture()
      fresh = "nuevo-#{System.unique_integer([:positive])}@example.com"

      {:ok, result} = Groups.invite(scope(user), group.id, [invitee.email, fresh])

      assert length(result.invited) == 2
      refute Map.has_key?(result, :already_registered)
      assert length(GroupsFixtures.notifications_of(group.id, "invitation")) == 2

      assert {:ok, %{invitations: [invitation]}} = Groups.list_dashboard(scope(invitee))
      assert invitation.group_id == group.id
    end

    test "reinvitar a cuenta registrada vuelve a enviar el email", %{user: user, group: group} do
      email = "re-#{System.unique_integer([:positive])}@example.com"
      membership = GroupsFixtures.invite_member(group, email)
      invitee = AccountsFixtures.user_fixture(email: email)
      {:ok, _} = Groups.respond_invitation(scope(invitee), membership.id, :reject)

      before = length(GroupsFixtures.notifications_of(group.id, "invitation"))

      {:ok, result} = Groups.invite(scope(user), group.id, [email])

      assert [%{status: "pendiente"}] = result.reinvited
      assert length(GroupsFixtures.notifications_of(group.id, "invitation")) == before + 1
    end

    test "sugerencias: solo los emails que tú has invitado, sin los ya activos en el grupo", %{
      user: user,
      group: group
    } do
      other_group = GroupsFixtures.group_fixture(user)

      {:ok, _} =
        Groups.invite(scope(user), other_group.id, ["prima@example.com", "tio@example.com"])

      # Otra persona invita a alguien en un grupo compartido: no es sugerencia tuya.
      stranger = AccountsFixtures.user_fixture()
      stranger_group = GroupsFixtures.group_fixture(stranger)
      {:ok, _} = Groups.invite(scope(stranger), stranger_group.id, ["ajeno@example.com"])

      assert Enum.sort(Groups.list_invite_contacts(scope(user), group.id)) ==
               ["prima@example.com", "tio@example.com"]

      {:ok, _} = Groups.invite(scope(user), group.id, ["prima@example.com"])
      assert Groups.list_invite_contacts(scope(user), group.id) == ["tio@example.com"]
      assert Groups.list_invite_contacts(scope(stranger), group.id) == []
      assert Groups.list_invite_contacts(scope(user), "no-es-un-uuid") == []
    end

    test "es idempotente para emails pendientes", %{user: user, group: group} do
      {:ok, _} = Groups.invite(scope(user), group.id, ["ana@example.com"])
      {:ok, result} = Groups.invite(scope(user), group.id, ["ANA@example.com"])
      assert result.invited == []
      assert [%Notification{}] = GroupsFixtures.notifications_of(group.id, "invitation")

      {:ok, _result} =
        Groups.invite(scope(user), group.id, ["ana@example.com"], resend: true)

      assert length(GroupsFixtures.notifications_of(group.id, "invitation")) == 2
    end

    test "validacion atomica: un email invalido no inserta nada", %{user: user, group: group} do
      assert {:error, %{invalid_emails: ["no-email"]}} =
               Groups.invite(scope(user), group.id, ["ana@example.com", "no-email"])

      assert Repo.aggregate(from(m in Membership, where: m.group_id == ^group.id), :count) == 1
    end

    test "rechaza en bloque si alguien ya es miembro aceptado", %{
      user: user,
      group: group
    } do
      GroupsFixtures.add_member(group, "luisa@example.com")

      assert {:error, %{already_members: ["luisa@example.com"]}} =
               Groups.invite(scope(user), group.id, ["carla@example.com", "Luisa@example.com"])

      assert GroupsFixtures.membership_of!(group, "carla@example.com") == nil
    end

    test "no permite invitar al email del creador", %{user: user, group: group} do
      assert {:error, :self_invite} =
               Groups.invite(scope(user), group.id, [String.upcase(user.email)])
    end

    test "no permite invitar sin emails", %{user: user, group: group} do
      assert {:error, :no_emails} = Groups.invite(scope(user), group.id, ["  ", ""])
    end

    test "reinvierta a una rechazada reseteandola a pendiente", %{user: user, group: group} do
      membership = GroupsFixtures.invite_member(group, "felix@example.com")
      invitee = AccountsFixtures.user_fixture(email: "felix@example.com")
      {:ok, _} = Groups.respond_invitation(scope(invitee), membership.id, :reject)

      {:ok, result} = Groups.invite(scope(user), group.id, ["felix@example.com"])

      assert [%{status: "pendiente"}] = result.reinvited
      reloaded = GroupsFixtures.reload_membership(membership.id)
      assert reloaded.status == "pendiente"
      assert reloaded.user_id == nil
    end

    test "solo el creador invita y solo en invitando", %{user: user} do
      group = GroupsFixtures.group_fixture(user)
      member = GroupsFixtures.add_member(group, "luisa@example.com")

      assert {:error, :cannot_invite} =
               Groups.invite(scope(member.user), group.id, ["nueva@example.com"])

      drawn = GroupsFixtures.drawn_group(user, 3)

      assert {:error, :already_drawn} =
               Groups.invite(scope(user), drawn.group.id, ["nueva@example.com"])
    end

    test "respeta el limite de 50 miembros activos", %{user: user} do
      group = GroupsFixtures.group_fixture(user)
      emails = for i <- 1..48, do: "bulk#{i}@example.com"
      {:ok, _} = Groups.invite(scope(user), group.id, emails)

      assert {:error, :member_limit_exceeded} =
               Groups.invite(scope(user), group.id, ["a@example.com", "b@example.com"])
    end

    test "reinvitar terminales tambien cuenta para el limite (51 activos)" do
      creator = AccountsFixtures.user_fixture()
      group = GroupsFixtures.group_fixture(creator)

      # Una rechazada (terminal, no cuenta como activa).
      rejected_email = "rechazada-#{System.unique_integer([:positive])}@example.com"
      membership = GroupsFixtures.invite_member(group, rejected_email)
      invitee = AccountsFixtures.user_fixture(email: rejected_email)
      {:ok, _} = Groups.respond_invitation(scope(invitee), membership.id, :reject)

      # 49 pendientes + creador = 50 activos.
      emails = for i <- 1..49, do: "bulk#{i}-#{System.unique_integer([:positive])}@example.com"
      {:ok, _} = Groups.invite(scope(creator), group.id, emails)

      assert {:error, :member_limit_exceeded} =
               Groups.invite(scope(creator), group.id, [rejected_email])

      # Atómico: nada mutó ni se encoló (la rechazada conserva su user_id).
      reloaded = GroupsFixtures.reload_membership(membership.id)
      assert reloaded.status == "rechazada"
      assert length(GroupsFixtures.notifications_of(group.id, "invitation")) == 50

      active =
        Repo.one(
          from m in Membership,
            where: m.group_id == ^group.id and m.status in ["aceptada", "pendiente"],
            select: count(m.id)
        )

      assert active == 50
    end

    test "lote mixto nuevo+reinvitado respeta el limite en conjunto" do
      creator = AccountsFixtures.user_fixture()
      group = GroupsFixtures.group_fixture(creator)

      leaver_email = "salido-#{System.unique_integer([:positive])}@example.com"
      membership = GroupsFixtures.invite_member(group, leaver_email)
      invitee = AccountsFixtures.user_fixture(email: leaver_email)
      {:ok, _} = Groups.respond_invitation(scope(invitee), membership.id, :accept)
      {:ok, _} = Groups.leave_group(scope(invitee), group.id)

      # 48 pendientes + creador = 49 activos.
      emails = for i <- 1..48, do: "bulk#{i}-#{System.unique_integer([:positive])}@example.com"
      {:ok, _} = Groups.invite(scope(creator), group.id, emails)

      fresh = "nuevo-#{System.unique_integer([:positive])}@example.com"

      # 49 activos + 1 reinvitada + 1 nueva = 51: bloque completo.
      assert {:error, :member_limit_exceeded} =
               Groups.invite(scope(creator), group.id, [leaver_email, fresh])

      assert GroupsFixtures.reload_membership(membership.id).status == "salido"
      assert GroupsFixtures.membership_of!(group, fresh) == nil
    end

    test "reinvitar hasta exactamente 50 activos funciona" do
      creator = AccountsFixtures.user_fixture()
      group = GroupsFixtures.group_fixture(creator)

      # 48 pendientes + creador = 49 activos + 1 rechazada → 50.
      emails = for i <- 1..48, do: "bulk#{i}-#{System.unique_integer([:positive])}@example.com"
      {:ok, _} = Groups.invite(scope(creator), group.id, emails)

      rejected_email = "rechazada-#{System.unique_integer([:positive])}@example.com"
      membership = GroupsFixtures.invite_member(group, rejected_email)
      invitee = AccountsFixtures.user_fixture(email: rejected_email)
      {:ok, _} = Groups.respond_invitation(scope(invitee), membership.id, :reject)

      {:ok, result} = Groups.invite(scope(creator), group.id, [rejected_email])

      assert [%{status: "pendiente"}] = result.reinvited

      active =
        Repo.one(
          from m in Membership,
            where: m.group_id == ^group.id and m.status in ["aceptada", "pendiente"],
            select: count(m.id)
        )

      assert active == 50
    end

    test "miembro con permiso invita pero no expulsa" do
      creator = AccountsFixtures.user_fixture()
      group = GroupsFixtures.group_fixture(creator)

      %{user: member_user, membership: member_membership} =
        GroupsFixtures.add_member(
          group,
          "ayudante-#{System.unique_integer([:positive])}@example.com"
        )

      nuevo = "nuevo-#{System.unique_integer([:positive])}@example.com"

      assert {:error, :cannot_invite} =
               Groups.invite(scope(member_user), group.id, [nuevo])

      assert {:ok, _} =
               Groups.set_can_invite(scope(creator), group.id, member_membership.id, true)

      assert GroupsFixtures.reload_membership(member_membership.id).can_invite == true

      assert {:ok, result} =
               Groups.invite(scope(member_user), group.id, [nuevo])

      assert [%{status: "pendiente"}] = result.invited

      # Quitar pendientes sí puede; expulsar aceptados, no.
      pending = GroupsFixtures.membership_of!(group, nuevo)

      assert {:ok, %{status: "expulsada"}} =
               Groups.remove_member(scope(member_user), group.id, pending.id)

      otro =
        GroupsFixtures.add_member(group, "otro-#{System.unique_integer([:positive])}@example.com")

      assert {:error, :only_creator} =
               Groups.remove_member(scope(member_user), group.id, otro.membership.id)
    end

    test "el permiso se puede retirar" do
      creator = AccountsFixtures.user_fixture()
      group = GroupsFixtures.group_fixture(creator)

      %{user: member_user, membership: member_membership} =
        GroupsFixtures.add_member(
          group,
          "ayudante-#{System.unique_integer([:positive])}@example.com"
        )

      assert {:ok, _} =
               Groups.set_can_invite(scope(creator), group.id, member_membership.id, true)

      assert {:ok, _} =
               Groups.set_can_invite(scope(creator), group.id, member_membership.id, false)

      assert GroupsFixtures.reload_membership(member_membership.id).can_invite == false

      assert {:error, :cannot_invite} =
               Groups.invite(
                 scope(member_user),
                 group.id,
                 ["otro-#{System.unique_integer([:positive])}@example.com"]
               )
    end

    test "set_can_invite valida actor, estado y objetivo" do
      creator = AccountsFixtures.user_fixture()
      group = GroupsFixtures.group_fixture(creator)

      %{user: member_user, membership: member_membership} =
        GroupsFixtures.add_member(
          group,
          "miembro-#{System.unique_integer([:positive])}@example.com"
        )

      pending =
        GroupsFixtures.invite_member(
          group,
          "pend-#{System.unique_integer([:positive])}@example.com"
        )

      creator_membership = GroupsFixtures.membership_of!(group, creator.email)

      # Solo el creador otorga.
      assert {:error, :only_creator} =
               Groups.set_can_invite(scope(member_user), group.id, member_membership.id, true)

      # No a pendientes.
      assert {:error, :grant_not_accepted} =
               Groups.set_can_invite(scope(creator), group.id, pending.id, true)

      # No al propio creador.
      assert {:error, :already_creator} =
               Groups.set_can_invite(scope(creator), group.id, creator_membership.id, true)

      # Id inexistente.
      assert {:error, :not_found} =
               Groups.set_can_invite(scope(creator), group.id, Ecto.UUID.generate(), true)

      # Solo en invitando.
      drawn = GroupsFixtures.drawn_group(creator, 3)
      %{membership: accepted} = hd(drawn.members)

      assert {:error, :already_drawn} =
               Groups.set_can_invite(scope(creator), drawn.group.id, accepted.id, true)
    end

    test "parse_emails/1 divide blobs pegados" do
      assert Groups.parse_emails(
               "ana@example.com, bruno@example.com\ncarla@example.com;dani@example.com"
             ) ==
               ["ana@example.com", "bruno@example.com", "carla@example.com", "dani@example.com"]
    end
  end

  describe "respond_invitation/3" do
    setup do
      user = AccountsFixtures.user_fixture()
      group = GroupsFixtures.group_fixture(user)
      membership = GroupsFixtures.invite_member(group, "sergio@example.com")
      %{creator: user, group: group, membership: membership}
    end

    test "aceptar vincula la cuenta solo con el email exacto", %{
      group: group,
      membership: membership
    } do
      otro = AccountsFixtures.user_fixture(email: "intruso@example.com")

      assert {:error, :email_mismatch} =
               Groups.respond_invitation(scope(otro), membership.id, :accept)

      invitee = AccountsFixtures.user_fixture(email: "SERGIO@example.com")

      assert {:ok, %{status: "aceptada", email: "sergio@example.com"}} =
               Groups.respond_invitation(scope(invitee), membership.id, :accept)

      reloaded = GroupsFixtures.reload_membership(membership.id)
      assert reloaded.user_id == invitee.id
      assert reloaded.joined_at
      assert reloaded.group_id == group.id
    end

    test "rechazar es definitivo para esa invitacion", %{membership: membership} do
      invitee = AccountsFixtures.user_fixture(email: "sergio@example.com")
      {:ok, _} = Groups.respond_invitation(scope(invitee), membership.id, :reject)

      assert {:error, :invalid_status} =
               Groups.respond_invitation(scope(invitee), membership.id, :accept)
    end

    test "no se responde dos veces ni una invitacion inexistente", %{membership: membership} do
      invitee = AccountsFixtures.user_fixture(email: "sergio@example.com")
      {:ok, _} = Groups.respond_invitation(scope(invitee), membership.id, :accept)

      assert {:error, :invalid_status} =
               Groups.respond_invitation(scope(invitee), membership.id, :accept)

      otro = AccountsFixtures.user_fixture()

      assert {:error, :not_found} =
               Groups.respond_invitation(scope(otro), Ecto.UUID.generate(), :accept)
    end

    test "cancelar el grupo caduca las invitaciones pendientes", %{
      creator: creator,
      group: group,
      membership: membership
    } do
      invitee = AccountsFixtures.user_fixture(email: "sergio@example.com")
      {:ok, _} = Groups.cancel_group(scope(creator), group.id)

      assert {:error, :group_cancelled} =
               Groups.respond_invitation(scope(invitee), membership.id, :accept)

      reloaded = GroupsFixtures.reload_membership(membership.id)
      assert reloaded.status == "caducada"
    end
  end

  describe "respond_invitation/3 con email confirmado cambiado (identidad user_id)" do
    setup do
      creator = AccountsFixtures.user_fixture()
      group = GroupsFixtures.group_fixture(creator)
      member = GroupsFixtures.add_member(group, "sergio@example.com")

      new_email = "nuevo-#{System.unique_integer([:positive])}@example.com"

      member.user
      |> Ecto.Changeset.change(email: new_email)
      |> Repo.update!()

      reloaded = Repo.get!(QuienEsMiAmigoInvisible.Accounts.User, member.user.id)

      %{creator: creator, group: group, member: member, new_email: new_email, user: reloaded}
    end

    test "aceptar una invitacion al email nuevo no duplica membresia (already_member)", %{
      creator: creator,
      group: group,
      member: member,
      new_email: new_email,
      user: user
    } do
      {:ok, %{invited: [%{membership_id: new_membership_id}]}} =
        Groups.invite(scope(creator), group.id, [new_email])

      assert {:error, :already_member} =
               Groups.respond_invitation(scope(user), new_membership_id, :accept)

      # La vieja sigue siendo la unica vinculada; la nueva no mutó.
      old = GroupsFixtures.reload_membership(member.membership.id)
      assert old.status == "aceptada"
      assert old.user_id == member.user.id

      new = GroupsFixtures.reload_membership(new_membership_id)
      assert new.status == "pendiente"
      assert new.user_id == nil

      linked =
        Repo.one(
          from m in Membership,
            where: m.group_id == ^group.id and m.user_id == ^member.user.id,
            select: count(m.id)
        )

      assert linked == 1

      # Sin duplicados las vistas por user_id no revientan (MultipleResults).
      assert {:ok, view} = Groups.get_group_view(scope(user), group.id)
      assert view.me.membership_id == member.membership.id
    end

    test "rechazar la invitacion nueva no vincula user_id (hueco ocupado)", %{
      creator: creator,
      group: group,
      new_email: new_email,
      user: user
    } do
      {:ok, %{invited: [%{membership_id: new_membership_id}]}} =
        Groups.invite(scope(creator), group.id, [new_email])

      assert {:ok, %{status: "rechazada"}} =
               Groups.respond_invitation(scope(user), new_membership_id, :reject)

      new = GroupsFixtures.reload_membership(new_membership_id)
      assert new.user_id == nil

      # La creadora puede reinvitarla despues sin chocar el indice unico.
      {:ok, %{reinvited: [%{status: "pendiente"}]}} =
        Groups.invite(scope(creator), group.id, [new_email])
    end

    test "tras la expulsion, la invitacion nueva al email nuevo se puede ver", %{
      creator: creator,
      group: group,
      member: member,
      new_email: new_email,
      user: user
    } do
      {:ok, _} = Groups.remove_member(scope(creator), group.id, member.membership.id)

      {:ok, %{invited: [%{membership_id: new_membership_id}]}} =
        Groups.invite(scope(creator), group.id, [new_email])

      # La membresía expulsada sigue vinculada a la cuenta, pero no tapa la
      # invitación pendiente (antes: :not_found en la pantalla del grupo).
      assert {:ok, view} = Groups.get_group_view(scope(user), group.id)
      assert view.me.membership_id == new_membership_id
      assert view.me.status == "pendiente"
    end

    test "membresia terminal se reconcilia pre-sorteo al aceptar la nueva", %{
      creator: creator,
      group: group,
      member: member,
      new_email: new_email,
      user: user
    } do
      {:ok, _} = Groups.remove_member(scope(creator), group.id, member.membership.id)

      expelled = GroupsFixtures.reload_membership(member.membership.id)
      assert expelled.status == "expulsada"
      assert expelled.user_id == member.user.id

      {:ok, %{invited: [%{membership_id: new_membership_id}]}} =
        Groups.invite(scope(creator), group.id, [new_email])

      assert {:ok, dto} = Groups.respond_invitation(scope(user), new_membership_id, :accept)
      assert dto.status == "aceptada"

      # La vieja queda terminal SIN user_id (auditoría intacta) y la nueva
      # toma la identidad: exactamente una fila con user_id.
      old = GroupsFixtures.reload_membership(member.membership.id)
      assert old.status == "expulsada"
      assert old.user_id == nil
      assert old.email == "sergio@example.com"

      new = GroupsFixtures.reload_membership(new_membership_id)
      assert new.user_id == member.user.id

      linked =
        Repo.one(
          from m in Membership,
            where: m.group_id == ^group.id and m.user_id == ^member.user.id,
            select: count(m.id)
        )

      assert linked == 1

      # El sorteo posterior funciona sin filas duplicadas.
      GroupsFixtures.add_member(group, "carla@example.com")
      {:ok, drawn} = Groups.draw_group(scope(creator), group.id)
      assert drawn.status == "sorteado"

      assert {:ok, view} = Groups.get_group_view(scope(user), group.id)
      assert view.me.membership_id == new_membership_id
      assert length(view.conversations) == 2
    end
  end

  describe "remove_member/4 y leave_group/3 (pre-sorteo)" do
    setup do
      creator = AccountsFixtures.user_fixture()
      group = GroupsFixtures.group_fixture(creator)
      member = GroupsFixtures.add_member(group, "luisa@example.com")
      %{creator: creator, group: group, member: member}
    end

    test "expulsar a un aceptado borra sus bloqueos", %{
      creator: creator,
      group: group,
      member: member
    } do
      otro = GroupsFixtures.add_member(group, "carla@example.com")

      GroupsFixtures.exclusion_fixture(group, creator, member.membership, otro.membership)
      GroupsFixtures.exclusion_fixture(group, creator, otro.membership, member.membership)

      {:ok, %{status: "expulsada"}} =
        Groups.remove_member(scope(creator), group.id, member.membership.id)

      assert Repo.aggregate(Exclusion, :count) == 0
      assert Groups.get_group_view(scope(member.user), group.id) == {:error, :not_found}
    end

    test "expulsar a un pendiente lo marca expulsada", %{creator: creator, group: group} do
      pending = GroupsFixtures.invite_member(group, "felix@example.com")
      {:ok, %{status: "expulsada"}} = Groups.remove_member(scope(creator), group.id, pending.id)
    end

    test "el creador no puede expulsarse a si mismo", %{creator: creator, group: group} do
      creator_membership = GroupsFixtures.membership_of!(group, creator.email)

      assert {:error, :cannot_remove_creator} =
               Groups.remove_member(scope(creator), group.id, creator_membership.id)
    end

    test "solo el creador expulsa", %{group: group, member: member} do
      otro = GroupsFixtures.add_member(group, "carla@example.com")

      assert {:error, :only_creator} =
               Groups.remove_member(scope(member.user), group.id, otro.membership.id)
    end

    test "un miembro con permiso quita pendientes pero no aceptados", %{
      creator: creator,
      group: group
    } do
      %{user: helper, membership: helper_m} =
        GroupsFixtures.add_member(
          group,
          "ayudante-#{System.unique_integer([:positive])}@example.com"
        )

      pending =
        GroupsFixtures.invite_member(
          group,
          "pend-#{System.unique_integer([:positive])}@example.com"
        )

      assert {:error, :cannot_invite} =
               Groups.remove_member(scope(helper), group.id, pending.id)

      assert {:ok, _} = Groups.set_can_invite(scope(creator), group.id, helper_m.id, true)

      assert {:ok, %{status: "expulsada"}} =
               Groups.remove_member(scope(helper), group.id, pending.id)

      otro =
        GroupsFixtures.add_member(group, "otro-#{System.unique_integer([:positive])}@example.com")

      assert {:error, :only_creator} =
               Groups.remove_member(scope(helper), group.id, otro.membership.id)
    end

    test "un miembro sale libremente, pierde acceso y no sale dos veces", %{
      group: group,
      member: member
    } do
      {:ok, %{status: "salido"}} = Groups.leave_group(scope(member.user), group.id)
      assert Groups.get_group_view(scope(member.user), group.id) == {:error, :not_found}
      assert {:error, :invalid_status} = Groups.leave_group(scope(member.user), group.id)
    end

    test "el creador no puede salir: debe transferir o cancelar", %{
      creator: creator,
      group: group
    } do
      assert {:error, :creator_must_transfer} = Groups.leave_group(scope(creator), group.id)
    end
  end

  describe "exclusiones" do
    setup do
      creator = AccountsFixtures.user_fixture()
      setup_ctx = GroupsFixtures.group_with_members(creator, 4)
      %{setup: setup_ctx, creator: creator}
    end

    test "crea bloqueos direccionales entre aceptados", %{setup: setup, creator: creator} do
      [a, b | _] = setup.members

      {:ok, exclusion} =
        Groups.add_exclusion(scope(creator), setup.group.id, %{
          giver_membership_id: a.membership.id,
          receiver_membership_id: b.membership.id
        })

      assert exclusion.giver_membership_id == a.membership.id

      assert {:ok, _} =
               Groups.add_exclusion(scope(creator), setup.group.id, %{
                 giver_membership_id: a.membership.id,
                 receiver_membership_id: b.membership.id
               })

      assert Repo.aggregate(Exclusion, :count) == 1
    end

    test "rechaza A → A y miembros no aceptados", %{setup: setup, creator: creator} do
      [a | _] = setup.members

      assert {:error, :self_exclusion} =
               Groups.add_exclusion(scope(creator), setup.group.id, %{
                 giver_membership_id: a.membership.id,
                 receiver_membership_id: a.membership.id
               })

      pending = GroupsFixtures.invite_member(setup.group, "felix@example.com")

      assert {:error, :members_not_accepted} =
               Groups.add_exclusion(scope(creator), setup.group.id, %{
                 giver_membership_id: a.membership.id,
                 receiver_membership_id: pending.id
               })
    end

    test "borra bloqueos y bloquea su edicion post-sorteo", %{setup: setup, creator: creator} do
      [a, b | _] = setup.members

      {:ok, exclusion} =
        Groups.add_exclusion(scope(creator), setup.group.id, %{
          giver_membership_id: a.membership.id,
          receiver_membership_id: b.membership.id
        })

      {:ok, _} = Groups.delete_exclusion(scope(creator), setup.group.id, exclusion.id)
      assert Repo.aggregate(Exclusion, :count) == 0

      :rand.seed(:exsss, {1, 2, 3})
      {:ok, _} = Groups.draw_group(scope(creator), setup.group.id)

      assert {:error, :already_drawn} =
               Groups.add_exclusion(scope(creator), setup.group.id, %{
                 giver_membership_id: a.membership.id,
                 receiver_membership_id: b.membership.id
               })
    end

    test "un miembro no creador no gestiona bloqueos", %{setup: setup} do
      [a, b | _] = setup.members

      assert {:error, :only_creator} =
               Groups.add_exclusion(scope(a.user), setup.group.id, %{
                 giver_membership_id: a.membership.id,
                 receiver_membership_id: b.membership.id
               })
    end

    test "bloqueos entre grupos distintos no colisionan (FK compuesto)", %{
      setup: setup,
      creator: creator
    } do
      [a | _] = setup.members
      other_creator = AccountsFixtures.user_fixture()
      other_setup = GroupsFixtures.group_with_members(other_creator, 3)
      other_member = hd(other_setup.members)

      assert {:error, :not_found} =
               Groups.add_exclusion(scope(creator), setup.group.id, %{
                 giver_membership_id: a.membership.id,
                 receiver_membership_id: other_member.membership.id
               })
    end
  end

  describe "list_dashboard/2" do
    test "agrupa mis grupos e invitaciones pendientes" do
      user = AccountsFixtures.user_fixture()
      creator = AccountsFixtures.user_fixture()

      setup =
        GroupsFixtures.group_with_members(creator, 3, %{
          name: "Con fecha",
          date_enabled: true,
          exchange_date: ~D[2026-12-24]
        })

      GroupsFixtures.add_existing_user(setup.group, user)

      {:ok, dashboard} = Groups.list_dashboard(scope(user))

      group_dto = Enum.find(dashboard.groups, &(&1.id == setup.group.id))
      assert group_dto.role == :member
      assert group_dto.member_count == 4
      assert group_dto.exchange_date == ~D[2026-12-24]

      other_group = GroupsFixtures.group_fixture(user, %{name: "Mio"})
      {:ok, dashboard} = Groups.list_dashboard(scope(user))
      mine = Enum.find(dashboard.groups, &(&1.id == other_group.id))
      assert mine.role == :creator

      invited = GroupsFixtures.invite_member(other_group, "sergio@example.com")
      invitee = AccountsFixtures.user_fixture(email: "sergio@example.com")

      {:ok, dashboard} = Groups.list_dashboard(scope(invitee))

      assert [%{membership_id: membership_id, group_name: "Mio", creator_name: _}] =
               dashboard.invitations

      assert membership_id == invited.id
    end

    test "un usuario sin grupos ni invitaciones ve listas vacias" do
      {:ok, dashboard} = Groups.list_dashboard(scope(AccountsFixtures.user_fixture()))
      assert dashboard.groups == []
      assert dashboard.invitations == []
    end

    test "los grupos archivados se ocultan salvo que se pidan" do
      user = AccountsFixtures.user_fixture()
      setup = GroupsFixtures.drawn_group(user, 3)
      {:ok, _} = Groups.archive_group(scope(user), setup.group.id)

      {:ok, dashboard} = Groups.list_dashboard(scope(user))
      assert dashboard.groups == []

      {:ok, dashboard} = Groups.list_dashboard(scope(user), include_archived: true)
      assert [%{archived?: true}] = dashboard.groups
    end

    test "un salido deja de ver el grupo en su dashboard" do
      creator = AccountsFixtures.user_fixture()
      setup = GroupsFixtures.group_with_members(creator, 3)
      member = hd(setup.members)

      {:ok, _} = Groups.leave_group(scope(member.user), setup.group.id)

      {:ok, dashboard} = Groups.list_dashboard(scope(member.user))
      assert dashboard.groups == []
    end
  end

  describe "get_group_view/2 (privacidad del lobby)" do
    setup do
      creator = AccountsFixtures.user_fixture()

      setup_ctx = GroupsFixtures.group_with_members(creator, 3, %{wishlist_enabled: true})
      pending = GroupsFixtures.invite_member(setup_ctx.group, "sergio@example.com")
      %{setup: setup_ctx, pending: pending}
    end

    test "un no miembro recibe not_found", %{setup: setup} do
      assert {:error, :not_found} =
               Groups.get_group_view(scope(AccountsFixtures.user_fixture()), setup.group.id)
    end

    test "el roster ofusca emails pendientes incluso para el creador", %{
      setup: setup,
      pending: pending
    } do
      {:ok, view} = Groups.get_group_view(scope(setup.creator.user), setup.group.id)

      pendiente = Enum.find(view.roster, &(&1.membership_id == pending.id))
      assert pendiente.email == "se***@example.com"
      assert inspect(view) |> String.contains?("sergio@example.com") == false

      member = hd(setup.members)
      {:ok, view} = Groups.get_group_view(scope(member.user), setup.group.id)
      pendiente = Enum.find(view.roster, &(&1.membership_id == pending.id))
      assert pendiente.email == "se***@example.com"
    end

    test "solo el creador ve los bloqueos", %{setup: setup} do
      [a, b | _] = setup.members

      GroupsFixtures.exclusion_fixture(
        setup.group,
        setup.creator.user,
        a.membership,
        b.membership
      )

      {:ok, view} = Groups.get_group_view(scope(setup.creator.user), setup.group.id)
      assert [%{giver_name: name}] = view.exclusions
      assert name == a.user.name

      {:ok, view} = Groups.get_group_view(scope(a.user), setup.group.id)
      assert view.exclusions == nil
    end

    test "el creador ve el diagnostico de sorteo; el miembro no", %{setup: setup} do
      {:ok, view} = Groups.get_group_view(scope(setup.creator.user), setup.group.id)
      assert view.draw_readiness.reason == :pending_invites

      {:ok, view} = Groups.get_group_view(scope(hd(setup.members).user), setup.group.id)
      assert view.draw_readiness == nil
    end

    test "una wishlist ajena nunca viaja en la vista", %{setup: setup} do
      [a, b | _] = setup.members

      {:ok, _} =
        Groups.update_wishlist(
          scope(a.user),
          setup.group.id,
          %{wishlist: "quiero calcetines raros"}
        )

      {:ok, view} = Groups.get_group_view(scope(b.user), setup.group.id)
      assert inspect(view) |> String.contains?("quiero calcetines raros") == false

      {:ok, view} = Groups.get_group_view(scope(setup.creator.user), setup.group.id)
      assert inspect(view) |> String.contains?("quiero calcetines raros") == false
    end

    test "invitado pendiente con user_id nil ve la vista por email exacto y sin roster", %{
      setup: setup
    } do
      membership = GroupsFixtures.invite_member(setup.group, "pendiente-sin-cuenta@example.com")
      invitee = AccountsFixtures.user_fixture(email: "pendiente-sin-cuenta@example.com")

      {:ok, view} = Groups.get_group_view(scope(invitee), setup.group.id)

      assert view.me.membership_id == membership.id
      assert view.me.status == "pendiente"
      assert view.roster == []
      assert view.conversations == []
      assert view.me.secret_color == nil

      assert :ok = Groups.subscribe(scope(invitee), setup.group.id)

      {:ok, _} =
        Groups.respond_invitation(scope(invitee), membership.id, :accept)

      {:ok, view} = Groups.get_group_view(scope(invitee), setup.group.id)
      assert view.me.status == "aceptada"
      assert Enum.count(view.roster, &(&1.status == "aceptada")) == 4
      assert view.group.member_count == 4
    end

    test "un tercero con otro email no ve el grupo aunque la invitacion siga viva", %{
      setup: setup
    } do
      GroupsFixtures.invite_member(setup.group, "invitado-ajeno@example.com")

      otro = AccountsFixtures.user_fixture(email: "tercero@example.com")

      assert {:error, :not_found} = Groups.get_group_view(scope(otro), setup.group.id)
      assert {:error, :not_found} = Groups.subscribe(scope(otro), setup.group.id)
    end
  end

  describe "update_wishlist/3" do
    setup do
      creator = AccountsFixtures.user_fixture()
      setup_ctx = GroupsFixtures.group_with_members(creator, 3, %{wishlist_enabled: true})
      %{setup: setup_ctx}
    end

    test "edita la wishlist propia", %{setup: setup} do
      member = hd(setup.members)

      {:ok, %{wishlist: wishlist}} =
        Groups.update_wishlist(scope(member.user), setup.group.id, %{wishlist: "talla M"})

      assert wishlist == "talla M"
    end

    test "requiere wishlist activada", %{setup: setup} do
      {:ok, _} =
        Groups.update_group(scope(setup.creator.user), setup.group.id, %{wishlist_enabled: false})

      member = hd(setup.members)

      assert {:error, :wishlist_disabled} =
               Groups.update_wishlist(scope(member.user), setup.group.id, %{wishlist: "x"})
    end

    test "se bloquea pasada la fecha de entrega", _ do
      creator = AccountsFixtures.user_fixture()

      setup_ctx =
        GroupsFixtures.group_with_members(creator, 3,
          wishlist_enabled: true,
          date_enabled: true,
          exchange_date: Date.add(Date.utc_today(), -1)
        )

      member = hd(setup_ctx.members)

      assert {:error, :wishlist_locked} =
               Groups.update_wishlist(scope(member.user), setup_ctx.group.id, %{wishlist: "x"})
    end

    test "el mismo dia de entrega sigue editable", _ do
      creator = AccountsFixtures.user_fixture()

      setup_ctx =
        GroupsFixtures.group_with_members(creator, 3,
          wishlist_enabled: true,
          date_enabled: true,
          exchange_date: Date.utc_today()
        )

      member = hd(setup_ctx.members)

      assert {:ok, _} =
               Groups.update_wishlist(scope(member.user), setup_ctx.group.id, %{wishlist: "x"})
    end

    test "una fecha huerfana con date_enabled apagado no bloquea", _ do
      creator = AccountsFixtures.user_fixture()

      setup_ctx =
        GroupsFixtures.group_with_members(creator, 3,
          wishlist_enabled: true,
          date_enabled: true,
          exchange_date: Date.add(Date.utc_today(), -1)
        )

      {:ok, _} =
        Groups.update_group(scope(creator), setup_ctx.group.id, %{date_enabled: false})

      member = hd(setup_ctx.members)

      assert {:ok, _} =
               Groups.update_wishlist(scope(member.user), setup_ctx.group.id, %{wishlist: "x"})
    end

    test "cancelado y archivado dejan la wishlist en solo lectura", _ do
      creator = AccountsFixtures.user_fixture()

      cancelled =
        GroupsFixtures.group_with_members(creator, 3, wishlist_enabled: true)

      {:ok, _} = Groups.cancel_group(scope(creator), cancelled.group.id)

      assert {:error, :group_cancelled} =
               Groups.update_wishlist(scope(hd(cancelled.members).user), cancelled.group.id, %{
                 wishlist: "x"
               })

      archived = GroupsFixtures.drawn_group(creator, 3, %{wishlist_enabled: true})
      {:ok, _} = Groups.archive_group(scope(creator), archived.group.id)

      assert {:error, :group_archived} =
               Groups.update_wishlist(scope(hd(archived.members).user), archived.group.id, %{
                 wishlist: "x"
               })
    end
  end

  describe "transfer_creator/3, archive_group/2, cancel_group/2" do
    setup do
      creator = AccountsFixtures.user_fixture()
      %{creator: creator, setup: GroupsFixtures.group_with_members(creator, 3)}
    end

    test "transfiere la corona a un aceptado y libera al creador", %{setup: setup} do
      member = hd(setup.members)

      {:ok, updated} =
        Groups.transfer_creator(scope(setup.creator.user), setup.group.id, member.membership.id)

      assert updated.creator_user_id == member.user.id

      assert {:error, :not_found} =
               Groups.draw_readiness(scope(setup.creator.user), setup.group.id)

      {:ok, view} = Groups.get_group_view(scope(setup.creator.user), setup.group.id)
      assert view.me.role == :member
      assert view.me.can_leave? == true
    end

    test "no transfiere a si mismo ni a no aceptados", %{setup: setup} do
      creator_membership = GroupsFixtures.membership_of!(setup.group, setup.creator.user.email)

      assert {:error, :already_creator} =
               Groups.transfer_creator(
                 scope(setup.creator.user),
                 setup.group.id,
                 creator_membership.id
               )

      pending = GroupsFixtures.invite_member(setup.group, "felix@example.com")

      assert {:error, :target_not_accepted} =
               Groups.transfer_creator(scope(setup.creator.user), setup.group.id, pending.id)
    end

    test "solo el creador transfiere", %{setup: setup} do
      [a, b | _] = setup.members

      assert {:error, :only_creator} =
               Groups.transfer_creator(scope(a.user), setup.group.id, b.membership.id)
    end

    test "archiva solo un grupo sorteado", %{creator: creator, setup: setup} do
      assert {:error, :not_drawn} = Groups.archive_group(scope(creator), setup.group.id)

      :rand.seed(:exsss, {7, 7, 7})
      {:ok, drawn} = Groups.draw_group(scope(creator), setup.group.id)
      {:ok, archived} = Groups.archive_group(scope(creator), drawn.id)
      assert archived.archived_at

      {:ok, archived_again} = Groups.archive_group(scope(creator), drawn.id)
      assert archived_again.archived_at == archived.archived_at
    end

    test "cancelar solo desde invitando y expira invitaciones", %{creator: creator, setup: setup} do
      pending = GroupsFixtures.invite_member(setup.group, "felix@example.com")
      {:ok, cancelled} = Groups.cancel_group(scope(creator), setup.group.id)
      assert cancelled.status == "cancelado"

      assert {:error, :group_cancelled} = Groups.cancel_group(scope(creator), setup.group.id)
      assert {:error, :group_cancelled} = Groups.draw_group(scope(creator), setup.group.id)

      assert {:error, :group_cancelled} =
               Groups.invite(scope(creator), setup.group.id, ["nueva@example.com"])

      assert GroupsFixtures.reload_membership(pending.id).status == "caducada"
    end

    test "otro miembro no puede cancelar ni archivar", %{setup: setup} do
      member = hd(setup.members)
      assert {:error, :only_creator} = Groups.cancel_group(scope(member.user), setup.group.id)
      assert {:error, :only_creator} = Groups.archive_group(scope(member.user), setup.group.id)
    end
  end

  describe "subscribe/2" do
    test "miembros aceptados se suscriben y reciben eventos genericos" do
      creator = AccountsFixtures.user_fixture()
      setup = GroupsFixtures.group_with_members(creator, 3)
      member = hd(setup.members)

      :ok = Groups.subscribe(scope(member.user), setup.group.id)

      {:ok, _} = Groups.update_group(scope(creator), setup.group.id, %{name: "Renombrado"})
      assert_receive {:groups, :group_updated, group_id, %{}}
      assert group_id == setup.group.id
    end

    test "no miembros y salidos no se suscriben" do
      creator = AccountsFixtures.user_fixture()
      setup = GroupsFixtures.group_with_members(creator, 3)

      assert {:error, :not_found} =
               Groups.subscribe(scope(AccountsFixtures.user_fixture()), setup.group.id)

      leaver = hd(setup.members)
      {:ok, _} = Groups.leave_group(scope(leaver.user), setup.group.id)

      assert {:error, :not_found} = Groups.subscribe(scope(leaver.user), setup.group.id)
    end
  end

  defp scope(user), do: QuienEsMiAmigoInvisible.Accounts.Scope.for_user(user)
end
