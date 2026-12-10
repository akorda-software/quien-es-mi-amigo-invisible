defmodule QuienEsMiAmigoInvisible.GroupsMemberNamesTest do
  @moduledoc """
  El nombre visible de cada miembro (también el del organizador) es
  siempre el de su cuenta (SPEC 2.2): si lo cambia en su perfil, cambia en
  todos sus grupos, chats y bandejas, y las pantallas abiertas se enteran.
  """

  use QuienEsMiAmigoInvisible.DataCase, async: true

  alias QuienEsMiAmigoInvisible.Accounts
  alias QuienEsMiAmigoInvisible.Accounts.User
  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisible.Groups.Membership
  alias QuienEsMiAmigoInvisible.AccountsFixtures
  alias QuienEsMiAmigoInvisible.GroupsFixtures
  alias QuienEsMiAmigoInvisible.Repo

  defp scope(user), do: QuienEsMiAmigoInvisible.Accounts.Scope.for_user(user)

  defp rename!(user, name) do
    {:ok, user} = Accounts.update_user_profile(user, %{name: name})
    user
  end

  test "el lobby muestra el nombre actual de cada cuenta, organizador incluido" do
    creator = AccountsFixtures.user_fixture(%{name: "Nombre Viejo Orga"})
    setup = GroupsFixtures.group_with_members(creator, 3)
    [member, other] = setup.members

    rename!(creator, "Orga Renombrada")
    rename!(member.user, "Miembro Renombrado")

    {:ok, view} = Groups.get_group_view(scope(other.user), setup.group.id)
    names = Enum.map(view.roster, & &1[:name])

    assert "Orga Renombrada" in names
    assert "Miembro Renombrado" in names
    refute "Nombre Viejo Orga" in names
    assert Enum.find(view.roster, & &1.is_creator?).name == "Orga Renombrada"

    {:ok, own_view} = Groups.get_group_view(scope(Repo.reload!(member.user)), setup.group.id)
    assert own_view.me.display_name == "Miembro Renombrado"
  end

  test "quien regala ve el nombre nuevo de su destinatario en chat, lista y bandeja" do
    creator = AccountsFixtures.user_fixture()
    setup = GroupsFixtures.drawn_group(creator, 3, %{mode: "clasica"})
    giver = hd(setup.members)

    conversation = GroupsFixtures.conversation_of!(giver.membership.id)
    receiver_membership = Repo.get!(Membership, conversation.receiver_membership_id)
    rename!(Repo.get!(User, receiver_membership.user_id), "Destino Renombrado")

    {:ok, dto} = Groups.get_conversation(scope(giver.user), conversation.id)
    assert dto.peer.name == "Destino Renombrado"

    {:ok, view} = Groups.get_group_view(scope(giver.user), setup.group.id)
    assert Enum.find(view.conversations, &(&1.side == :giving)).label == "Destino Renombrado"

    [entry] = Groups.list_inbox(scope(giver.user), only: conversation.id)
    assert entry.peer_name == "Destino Renombrado"
  end

  test "cambiar el nombre avisa en vivo a sus grupos y refresca las bandejas" do
    creator = AccountsFixtures.user_fixture()
    setup = GroupsFixtures.group_with_members(creator, 3)
    [member, other] = setup.members
    group_id = setup.group.id

    :ok = Groups.subscribe(scope(other.user), group_id)
    :ok = Groups.subscribe_inbox(scope(other.user))

    rename!(member.user, "Nombre Nuevo")

    assert_receive {:groups, :member_renamed, ^group_id, _meta}
    assert_receive {:inbox, :refresh, _meta}
  end

  test "guardar el perfil sin cambiar el nombre no molesta a nadie" do
    creator = AccountsFixtures.user_fixture()
    setup = GroupsFixtures.group_with_members(creator, 2)
    [member] = setup.members

    :ok = Groups.subscribe(scope(creator), setup.group.id)

    rename!(member.user, member.user.name)

    refute_receive {:groups, :member_renamed, _group_id, _meta}
  end
end
