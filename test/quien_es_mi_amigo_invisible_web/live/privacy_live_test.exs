defmodule QuienEsMiAmigoInvisibleWeb.PrivacyLiveTest do
  @moduledoc """
  Pruebas de fuga de información (SPEC sección 13): en ciego, solo viajan
  los dos colores permitidos (propio + destino) y ningún nombre en los
  chats; la wishlist ajena solo la ve el giver correspondiente; el creador
  no tiene superpoderes; y el 403 de grupo ajeno no filtra su nombre.

  La inspección del HTML se hace con LazyHTML/elementos acotados, nunca
  contra el documento completo sin filtro.
  """

  use QuienEsMiAmigoInvisibleWeb.ConnCase, async: true

  import Ecto.Query
  import Phoenix.LiveViewTest
  import QuienEsMiAmigoInvisible.GroupsFixtures

  alias QuienEsMiAmigoInvisible.Accounts.User
  alias QuienEsMiAmigoInvisible.AccountsFixtures
  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisible.Repo

  test "tras abandonar en ciego muestra el chat nuevo y el cerrado queda en la bandeja", %{
    conn: conn
  } do
    setup = drawn_group(AccountsFixtures.user_fixture(), 3, %{mode: "ciega"})
    leaver = hd(setup.members)
    old = Repo.get_by!(Groups.Conversation, receiver_membership_id: leaver.membership.id)
    giver = Repo.get!(Groups.Membership, old.giver_membership_id)
    user = Repo.get!(User, giver.user_id)
    {:ok, view, _} = conn |> log_in_user(user) |> then(&live(&1, ~p"/groups/#{setup.group.id}"))

    assert {:ok, _} =
             Groups.leave_group(scope(leaver.user), setup.group.id, confirm_two_left: true)

    {:ok, data} = Groups.get_group_view(scope(user), setup.group.id)
    active = Enum.find(data.conversations, &(&1.side == :giving and &1.status == "active"))

    assert has_element?(view, "#open-giving[href='/conversations/#{active.id}']")
    refute has_element?(view, "a[href='/conversations/#{old.id}']")

    {:ok, inbox, _} = conn |> log_in_user(user) |> then(&live(&1, ~p"/chats"))
    assert has_element?(inbox, "#chats-#{old.id}.inbox-row--closed")
    refute render(element(inbox, "#chats-#{old.id}")) =~ leaver.user.name
  end

  describe "modo ciego: colores" do
    setup do
      creator = AccountsFixtures.user_fixture()
      setup = drawn_group(creator, 4, %{name: "Cofradía del misterio", mode: "ciega"})

      %{
        setup: setup,
        group: setup.group,
        creator: setup.creator,
        members: setup.members
      }
    end

    test "cada miembro solo ve su color y el destino en el grupo", %{
      setup: setup,
      group: group
    } do
      all_participants = [setup.creator | setup.members]

      Enum.each(all_participants, fn participant ->
        {:ok, view, _html} =
          Phoenix.ConnTest.build_conn()
          |> log_in_user(participant.user)
          |> then(&live(&1, ~p"/groups/#{group.id}"))

        html = render(element(view, "#group-page"))

        {own, target} = allowed_colors(participant)
        others = other_colors(participant, all_participants)

        assert html =~ color_word(own)
        assert html =~ color_word(target)

        Enum.each(others, fn color ->
          refute html =~ color_word(color),
                 "fuga: #{participant.user.email} ve el color ajeno #{color}"
        end)
      end)
    end

    test "las conversaciones no contienen nombres de personas", %{setup: setup} do
      all_participants = [setup.creator | setup.members]

      Enum.each(all_participants, fn participant ->
        conversation = conversation_of!(participant.membership.id)

        {:ok, view, _html} =
          Phoenix.ConnTest.build_conn()
          |> log_in_user(participant.user)
          |> then(&live(&1, ~p"/conversations/#{conversation.id}"))

        html = render(element(view, "#conversation-page"))

        {own, target} = allowed_colors(participant)
        assert html =~ color_word(own)
        assert html =~ color_word(target)

        Enum.each(all_participants -- [participant], fn other ->
          refute html =~ other.user.name
          refute html =~ other.user.email
        end)
      end)
    end

    test "el creador tampoco ve colores ajenos (sin superpoderes)", %{
      setup: setup,
      group: group,
      members: members
    } do
      {:ok, view, _html} =
        Phoenix.ConnTest.build_conn()
        |> log_in_user(setup.creator.user)
        |> then(&live(&1, ~p"/groups/#{group.id}"))

      html = render(element(view, "#group-page"))

      {own, target} = allowed_colors(setup.creator)

      Enum.each(members, fn member ->
        {member_own, _} = allowed_colors(member)
        member_color = color_word(member_own)

        if member_own not in [own, target] do
          refute html =~ member_color,
                 "fuga: el creador ve el color ajeno #{member_color}"
        end
      end)

      assert html =~ color_word(own)
      assert html =~ color_word(target)
    end

    test "el creador no puede abrir conversaciones ajenas", %{
      setup: setup,
      group: group
    } do
      creator = setup.creator

      [foreign_conversation | _] =
        Repo.all(
          from c in QuienEsMiAmigoInvisible.Groups.Conversation,
            where:
              c.group_id == ^group.id and
                c.giver_membership_id != ^creator.membership.id and
                c.receiver_membership_id != ^creator.membership.id
        )

      assert {:error, {_kind, %{to: to}}} =
               Phoenix.ConnTest.build_conn()
               |> log_in_user(creator.user)
               |> then(&live(&1, ~p"/conversations/#{foreign_conversation.id}"))

      assert to == ~p"/dashboard"
    end
  end

  describe "wishlists: solo el giver correspondiente" do
    setup do
      creator = AccountsFixtures.user_fixture()
      setup = drawn_group(creator, 4, %{name: "Deseos cruzados", wishlist_enabled: true})

      all = [setup.creator | setup.members]

      Enum.each(all, fn participant ->
        Groups.update_wishlist(
          QuienEsMiAmigoInvisible.Accounts.Scope.for_user(participant.user),
          setup.group.id,
          %{"wishlist" => "deseo-secreto-de-#{participant.user.id}"}
        )
      end)

      %{setup: Map.put(setup, :all, all), group: setup.group}
    end

    test "en clásica el giver ve la wishlist de su destino y ninguna otra", %{setup: setup} do
      Enum.each(setup.all, fn participant ->
        conversation = conversation_of!(participant.membership.id)
        target = target_of(participant)

        {:ok, view, _html} =
          Phoenix.ConnTest.build_conn()
          |> log_in_user(participant.user)
          |> then(&live(&1, ~p"/conversations/#{conversation.id}"))

        html = render(element(view, "#conversation-page"))

        assert html =~ "deseo-secreto-de-#{target.user.id}"

        others =
          Enum.reject(setup.all, &(&1.user.id in [participant.user.id, target.user.id]))

        Enum.each(others, fn other ->
          refute html =~ "deseo-secreto-de-#{other.user.id}"
        end)
      end)
    end

    test "la vista de recibir jamás muestra wishlist del emisor", %{setup: setup} do
      [participant | _] = setup.members

      receiving_conversation =
        Repo.one(
          from c in QuienEsMiAmigoInvisible.Groups.Conversation,
            where: c.receiver_membership_id == ^participant.membership.id and c.status == "active"
        )

      giver = giver_of(receiving_conversation.giver_membership_id)

      {:ok, view, html} =
        Phoenix.ConnTest.build_conn()
        |> log_in_user(participant.user)
        |> then(&live(&1, ~p"/conversations/#{receiving_conversation.id}"))

      assert html =~ "Tu amigo invisible"
      refute render(view) =~ "deseo-secreto-de-#{giver.user.id}"
      refute render(view) =~ giver.user.name
    end

    test "el grupo no muestra wishlists ajenas", %{setup: setup, group: group} do
      [participant | others] = setup.members

      {:ok, view, html} =
        Phoenix.ConnTest.build_conn()
        |> log_in_user(participant.user)
        |> then(&live(&1, ~p"/groups/#{group.id}"))

      assert html =~ "deseo-secreto-de-#{participant.user.id}"

      Enum.each(others, fn other ->
        refute render(view) =~ "deseo-secreto-de-#{other.user.id}"
      end)
    end
  end

  describe "grupo ajeno" do
    test "el 403 no revela el nombre del grupo", %{conn: conn} do
      creator = AccountsFixtures.user_fixture()
      group = group_fixture(creator, name: "Secreto Absoluto 9000")
      outsider = AccountsFixtures.user_fixture()

      assert {:error, {_kind, %{to: to}}} =
               conn |> log_in_user(outsider) |> then(&live(&1, ~p"/groups/#{group.id}"))

      assert to == ~p"/dashboard"
    end
  end

  # ------------------------------------------------------------------
  # Helpers
  # ------------------------------------------------------------------

  defp colors_map(group_id) do
    Repo.all(
      from m in QuienEsMiAmigoInvisible.Groups.Membership,
        where: m.group_id == ^group_id and m.status == "aceptada",
        select: {m.id, m.secret_color}
    )
    |> Map.new()
  end

  # {color propio, color destino}
  defp allowed_colors(participant) do
    conversation = conversation_of!(participant.membership.id)
    colors = colors_map(conversation.group_id)

    {colors[participant.membership.id], colors[conversation.receiver_membership_id]}
  end

  defp other_colors(participant, all) do
    {own, target} = allowed_colors(participant)
    group_id = conversation_of!(participant.membership.id).group_id
    colors = colors_map(group_id)

    all
    |> Enum.reject(&(&1.membership.id == participant.membership.id))
    |> Enum.map(fn other -> {own, target, colors[other.membership.id]} end)
    |> Enum.filter(fn {own, target, color} -> color != own and color != target end)
    |> Enum.map(fn {_, _, color} -> color end)
  end

  defp target_of(participant) do
    conversation = conversation_of!(participant.membership.id)
    giver_of(conversation.receiver_membership_id)
  end

  defp giver_of(membership_id) do
    membership = Repo.get!(QuienEsMiAmigoInvisible.Groups.Membership, membership_id)

    %{
      membership: membership,
      user: Repo.get!(User, membership.user_id)
    }
  end

  # Del color "Rojo 🔥" usamos la palabra humana (el emoji puede coincidir
  # con el decorativo del 404/landing).
  defp color_word(color) when is_binary(color) do
    color
    |> String.split()
    |> Enum.reject(&String.match?(&1, ~r/[\x{1F300}-\x{1FAFF}\x{2600}-\x{27BF}]/u))
    |> Enum.join(" ")
  end
end
