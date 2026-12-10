defmodule QuienEsMiAmigoInvisible.GroupsFixtures do
  @moduledoc """
  Helpers de test para el dominio de grupos vía el contexto público
  `QuienEsMiAmigoInvisible.Groups`.

  Todos los fixtures usan las funciones públicas del contexto (nunca
  `Repo.insert!` directo) para que los datos arrastren los mismos
  invariantes que producción.
  """

  import Ecto.Query

  alias QuienEsMiAmigoInvisible.Accounts.Scope
  alias QuienEsMiAmigoInvisible.AccountsFixtures
  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisible.Repo

  def valid_group_attributes(attrs \\ %{}) do
    Enum.into(attrs, %{name: "Fiesta #{System.unique_integer([:positive])}", mode: "clasica"})
  end

  @doc """
  Crea un grupo (estado `invitando`) para `user` con su membresía de creador.
  """
  def group_fixture(user, attrs \\ %{}) do
    {:ok, %{group: group}} = Groups.create_group(scope(user), valid_group_attributes(attrs))
    group
  end

  @doc """
  Invita un email al grupo y deja la invitación pendiente.
  """
  def invite_member(group, email) do
    {:ok, %{invited: [%{membership_id: membership_id}]}} =
      Groups.invite(creator_scope(group), group.id, [email])

    Repo.get!(QuienEsMiAmigoInvisible.Groups.Membership, membership_id)
  end

  @doc """
  Invita, crea la cuenta confirmada con ese email exacto y acepta.
  Devuelve `%{user: user, membership: membership}`.
  """
  def add_member(group, email) do
    membership = invite_member(group, email)
    user = AccountsFixtures.user_fixture(email: email)

    {:ok, _} = Groups.respond_invitation(scope(user), membership.id, :accept)

    %{user: user, membership: reload_membership(membership.id)}
  end

  @doc """
  Grupo con `count` miembros aceptados (creador incluido) listo para sortear.
  Devuelve `%{group: group, creator: %{user:.., membership:..}, members: [..]}`.

  Los `joined_at` se escalonan un segundo por miembro: `joined_at` tiene
  precisión de segundo y miembros creados dentro del mismo segundo
  empatarían en `order_by: joined_at` (accepted_memberships), haciendo
  el orden del sorteo inestable entre ejecuciones.
  """
  def group_with_members(user, count, attrs \\ %{}) do
    group = group_fixture(user, attrs)
    creator_membership = membership_of!(group, user.email)

    members =
      for i <- 2..count do
        email = "miembro#{i}-#{System.unique_integer([:positive])}@example.com"
        %{user: member_user, membership: membership} = add_member(group, email)

        membership =
          membership
          |> Ecto.Changeset.change(
            joined_at: DateTime.add(DateTime.utc_now(:second), -(count - i + 1))
          )
          |> Repo.update!()

        %{user: member_user, membership: membership}
      end

    %{
      group: Repo.reload!(group),
      creator: %{user: user, membership: creator_membership},
      members: members
    }
  end

  @doc """
  Grupo sorteado. Acepta `seed` para un sorteo determinista.
  """
  def drawn_group(user, count, attrs \\ %{}, seed \\ {2026, 9, 5}) do
    setup = group_with_members(user, count, attrs)
    :rand.seed(:exsss, seed)
    {:ok, group} = Groups.draw_group(scope(user), setup.group.id)
    %{setup | group: group}
  end

  @doc """
  Crea un bloqueo `giver → receiver` entre dos membresías aceptadas.
  """
  def exclusion_fixture(group, creator, giver_membership, receiver_membership) do
    {:ok, exclusion} =
      Groups.add_exclusion(scope(creator), group.id, %{
        giver_membership_id: giver_membership.id,
        receiver_membership_id: receiver_membership.id
      })

    exclusion
  end

  @doc """
  Invita y acepta a un usuario que ya tiene cuenta con ese email.
  """
  def add_existing_user(group, user) do
    membership = invite_member(group, user.email)
    {:ok, _} = Groups.respond_invitation(scope(user), membership.id, :accept)
    reload_membership(membership.id)
  end

  @doc """
  Recupera una membresía por email dentro del grupo.
  """
  def membership_of!(group, email) do
    email = String.downcase(String.trim(email))

    Repo.get_by(QuienEsMiAmigoInvisible.Groups.Membership,
      group_id: group.id,
      email: email
    )
  end

  @doc """
  Recarga una membresía por ID.
  """
  def reload_membership(id) do
    Repo.get!(QuienEsMiAmigoInvisible.Groups.Membership, id)
  end

  @doc """
  Conversación activa donde `giver_membership` regala.
  """
  def conversation_of!(giver_membership_id) do
    Repo.one(
      from c in QuienEsMiAmigoInvisible.Groups.Conversation,
        where: c.giver_membership_id == ^giver_membership_id and c.status == "active"
    )
  end

  @doc """
  Todas las conversaciones activas del grupo.
  """
  def active_conversations(group_id) do
    Repo.all(
      from c in QuienEsMiAmigoInvisible.Groups.Conversation,
        where: c.group_id == ^group_id and c.status == "active"
    )
  end

  @doc """
  Notificaciones encoladas del grupo (outbox).
  """
  def notifications_of(group_id, kind \\ nil) do
    query =
      from(n in QuienEsMiAmigoInvisible.Groups.Notification, where: n.group_id == ^group_id)

    query =
      if kind do
        where(query, [n], n.kind == ^kind)
      else
        query
      end

    Repo.all(query)
  end

  def scope(user), do: Scope.for_user(user)

  defp creator_scope(group) do
    user = Repo.get!(QuienEsMiAmigoInvisible.Accounts.User, group.creator_user_id)
    Scope.for_user(user)
  end
end
