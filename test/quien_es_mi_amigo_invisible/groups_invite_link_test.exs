defmodule QuienEsMiAmigoInvisible.GroupsInviteLinkTest do
  @moduledoc """
  Enlace de invitación: quién lo crea y lo cambia, qué enseña sin sesión y
  cómo se entra con él (nuevo, pendiente, salido, expulsado, límite).
  """

  use QuienEsMiAmigoInvisible.DataCase, async: true

  alias QuienEsMiAmigoInvisible.AccountsFixtures
  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisible.GroupsFixtures

  defp scope(user), do: GroupsFixtures.scope(user)

  setup do
    creator = AccountsFixtures.user_fixture()
    group = GroupsFixtures.group_fixture(creator, name: "Navidad con enlace")
    {:ok, token} = Groups.invite_link(scope(creator), group.id)
    %{creator: creator, group: group, token: token}
  end

  describe "invite_link/2 y reset_invite_link/2" do
    test "el creador obtiene siempre el mismo enlace hasta cambiarlo", ctx do
      assert {:ok, same} = Groups.invite_link(scope(ctx.creator), ctx.group.id)
      assert same == ctx.token
      assert byte_size(ctx.token) >= 20

      assert {:ok, new} = Groups.reset_invite_link(scope(ctx.creator), ctx.group.id)
      assert new != ctx.token
      assert {:error, :not_found} = Groups.get_invite_preview(ctx.token)
      assert {:ok, _} = Groups.get_invite_preview(new)
    end

    test "quien no puede invitar no ve ni cambia el enlace", ctx do
      stranger = AccountsFixtures.user_fixture()

      assert {:error, :cannot_invite} = Groups.invite_link(scope(stranger), ctx.group.id)
      assert {:error, :only_creator} = Groups.reset_invite_link(scope(stranger), ctx.group.id)
    end

    test "la vista del grupo enseña el enlace solo a quien puede invitar", ctx do
      member = AccountsFixtures.user_fixture()
      GroupsFixtures.add_existing_user(ctx.group, member)

      {:ok, view} = Groups.get_group_view(scope(ctx.creator), ctx.group.id)
      assert view.group.invite_token == ctx.token

      {:ok, view} = Groups.get_group_view(scope(member), ctx.group.id)
      assert view.group.invite_token == nil
    end
  end

  describe "get_invite_preview/1" do
    test "enseña el grupo y quién lo organiza, sin miembros", ctx do
      assert {:ok, preview} = Groups.get_invite_preview(ctx.token)
      assert preview.group_name == "Navidad con enlace"
      assert preview.creator_name == ctx.creator.name
      assert preview.open?
      refute Map.has_key?(preview, :roster)

      assert {:error, :not_found} = Groups.get_invite_preview("no-existe")
      assert {:error, :not_found} = Groups.get_invite_preview("")
    end
  end

  describe "join_by_link/2" do
    test "una cuenta nueva entra aceptada con su nombre", ctx do
      user = AccountsFixtures.user_fixture()

      assert {:ok, %{group_id: group_id, joined?: true}} =
               Groups.join_by_link(scope(user), ctx.token)

      assert group_id == ctx.group.id
      assert {:ok, %{me: %{status: "aceptada"}}} = Groups.get_group_view(scope(user), group_id)

      # Volver a entrar no duplica nada.
      assert {:ok, %{joined?: false}} = Groups.join_by_link(scope(user), ctx.token)
    end

    test "con una invitación pendiente a su email, la acepta", ctx do
      user = AccountsFixtures.user_fixture()
      pending = GroupsFixtures.invite_member(ctx.group, user.email)

      assert {:ok, %{joined?: true}} = Groups.join_by_link(scope(user), ctx.token)
      assert GroupsFixtures.reload_membership(pending.id).status == "aceptada"
      assert GroupsFixtures.reload_membership(pending.id).user_id == user.id
    end

    test "quien salió vuelve; quien fue expulsado no", ctx do
      leaver = AccountsFixtures.user_fixture()
      expelled = AccountsFixtures.user_fixture()
      {:ok, _} = Groups.join_by_link(scope(leaver), ctx.token)
      {:ok, _} = Groups.join_by_link(scope(expelled), ctx.token)

      {:ok, _} = Groups.leave_group(scope(leaver), ctx.group.id)

      {:ok, %{roster: roster}} = Groups.get_group_view(scope(ctx.creator), ctx.group.id)
      target = Enum.find(roster, &(&1[:name] == expelled.name))
      {:ok, _} = Groups.remove_member(scope(ctx.creator), ctx.group.id, target.membership_id)

      assert {:ok, %{joined?: true}} = Groups.join_by_link(scope(leaver), ctx.token)
      assert {:error, :expelled} = Groups.join_by_link(scope(expelled), ctx.token)
    end

    test "un enlace cambiado, o un grupo ya sorteado, no deja entrar", ctx do
      {:ok, new_token} = Groups.reset_invite_link(scope(ctx.creator), ctx.group.id)
      user = AccountsFixtures.user_fixture()
      assert {:error, :not_found} = Groups.join_by_link(scope(user), ctx.token)

      for _ <- 1..2,
          do: {:ok, _} = Groups.join_by_link(scope(AccountsFixtures.user_fixture()), new_token)

      {:ok, _} = Groups.draw_group(scope(ctx.creator), ctx.group.id)

      assert {:error, :already_drawn} = Groups.join_by_link(scope(user), new_token)
      assert {:ok, %{open?: false}} = Groups.get_invite_preview(new_token)
    end
  end

  describe "imagen de vista previa" do
    # PNG mínimo con cabecera IHDR de 1200×630 (lo único que se comprueba).
    defp png(width \\ 1200, height \\ 630) do
      <<137, 80, 78, 71, 13, 10, 26, 10, 13::32, "IHDR", width::32, height::32, 8, 6, 0, 0, 0,
        0::32>>
    end

    test "quien invita la guarda y se sirve por el token", ctx do
      assert :error = Groups.invite_image(ctx.token)

      assert {:ok, "abc123"} =
               Groups.put_invite_image(scope(ctx.creator), ctx.group.id, png(), "abc123")

      assert {:ok, image, "abc123"} = Groups.invite_image(ctx.token)
      assert image == png()
      assert {:ok, %{invite_image_key: "abc123"}} = Groups.get_invite_preview(ctx.token)
    end

    test "solo PNG de 1200×630 y de quien puede invitar", ctx do
      assert {:error, :invalid_image} =
               Groups.put_invite_image(scope(ctx.creator), ctx.group.id, "no es png", "k")

      assert {:error, :invalid_image} =
               Groups.put_invite_image(scope(ctx.creator), ctx.group.id, png(800, 600), "k")

      stranger = AccountsFixtures.user_fixture()

      assert {:error, :cannot_invite} =
               Groups.put_invite_image(scope(stranger), ctx.group.id, png(), "k")
    end
  end
end
