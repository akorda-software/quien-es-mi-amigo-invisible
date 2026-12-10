defmodule QuienEsMiAmigoInvisibleWeb.GroupLiveTest do
  @moduledoc """
  Flujos de la UI de grupo (SPEC 3-7 y 12): creación, invitación directa,
  lobby, bloqueos, sorteo con confirmación de servidor, post-sorteo,
  archivado, cancelación, wishlist y pérdida de acceso por expulsión.
  """

  use QuienEsMiAmigoInvisibleWeb.ConnCase, async: true

  import Ecto.Query
  import Phoenix.LiveViewTest
  import QuienEsMiAmigoInvisible.GroupsFixtures

  alias QuienEsMiAmigoInvisible.Accounts.User
  alias QuienEsMiAmigoInvisible.AccountsFixtures
  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisible.Repo

  defp reload_group(id), do: Repo.get!(QuienEsMiAmigoInvisible.Groups.Group, id)

  defp expected_error(:pending_invites), do: "Todavía hay invitaciones pendientes."
  defp expected_error(:min_members), do: "Hacen falta al menos 3 miembros aceptados."

  defp mask_local(email) do
    [local, domain] = String.split(email, "@")

    prefix =
      if String.length(local) >= 3, do: String.slice(local, 0, 2), else: String.slice(local, 0, 1)

    "#{prefix}***@#{domain}"
  end

  describe "crear grupo" do
    setup %{conn: conn} do
      user = AccountsFixtures.user_fixture()
      %{conn: log_in_user(conn, user), user: user}
    end

    test "muestra radios de modalidad con explicaciones", %{conn: conn} do
      {:ok, view, html} = live(conn, ~p"/groups/new")

      assert has_element?(view, "#group-form")
      assert has_element?(view, "#group_mode-clasica")
      assert has_element?(view, "#group_mode-ciega")
      assert html =~ "no se puede cambiar luego"
      assert html =~ "color secreto"
    end

    test "crea un grupo clasico y navega a el", %{conn: conn, user: user} do
      {:ok, view, _html} = live(conn, ~p"/groups/new")

      view
      |> element("#group-form")
      |> render_submit(%{"group" => %{"name" => "Familia Navidad", "mode" => "clasica"}})

      assert_redirect(view)

      group =
        Repo.one(
          from g in QuienEsMiAmigoInvisible.Groups.Group, where: g.creator_user_id == ^user.id
        )

      assert group.name == "Familia Navidad"
      assert group.mode == "clasica"
      assert group.status == "invitando"
    end

    test "crea un grupo ciego con opcionales", %{conn: conn, user: user} do
      {:ok, view, _html} = live(conn, ~p"/groups/new")

      view
      |> element("#group-form")
      |> render_submit(%{
        "group" => %{
          "name" => "Pandilla ciega",
          "mode" => "ciega",
          "budget_enabled" => "true",
          "budget_amount" => "25",
          "budget_currency" => "EUR",
          "date_enabled" => "true",
          "exchange_date" => "2026-12-24",
          "wishlist_enabled" => "true"
        }
      })

      assert_redirect(view)

      {:ok, %{groups: [group]}} = Groups.list_dashboard(scope(user))
      assert group.mode == "ciega"
      assert group.budget_enabled
      assert group.wishlist_enabled
    end

    test "presupuesto activado sin importe muestra error", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/groups/new")

      html =
        view
        |> element("#group-form")
        |> render_submit(%{
          "group" => %{"name" => "Sin pasta", "mode" => "clasica", "budget_enabled" => "true"}
        })

      assert html =~ "falta el importe del presupuesto"
    end
  end

  describe "errores del formulario en inglés" do
    test "el resumen del flash va traducido", %{conn: conn} do
      conn = %{log_in_user(conn, AccountsFixtures.user_fixture()) | host: "en.localhost"}
      {:ok, view, _html} = live(conn, ~p"/groups/new")

      view
      |> element("#group-form")
      |> render_submit(%{
        "group" => %{"name" => "No cash", "mode" => "clasica", "budget_enabled" => "true"}
      })

      assert has_element?(view, "#flash-error", "the budget amount is missing")
      refute has_element?(view, "#flash-error", "falta el importe")
    end
  end

  describe "acceso" do
    setup %{conn: conn} do
      creator = AccountsFixtures.user_fixture()
      group = group_fixture(creator, name: "Grupo Ultrasecreto")
      %{conn: conn, creator: creator, group: group}
    end

    test "un no miembro recibe salida amable sin nombre del grupo", %{conn: conn, group: group} do
      outsider = AccountsFixtures.user_fixture()
      conn = log_in_user(conn, outsider)

      assert {:error, {_kind, %{to: to}}} = live(conn, ~p"/groups/#{group.id}")
      assert to == ~p"/dashboard"
    end

    test "un UUID invalido no tumba la vista", %{conn: conn} do
      user = AccountsFixtures.user_fixture()
      conn = log_in_user(conn, user)

      assert {:error, {_kind, %{to: to}}} = live(conn, "/groups/no-es-un-uuid")
      assert to == ~p"/dashboard"
    end

    test "sin sesion redirige a login", %{conn: conn, group: group} do
      assert {:error, {_kind, %{to: to}}} = live(conn, ~p"/groups/#{group.id}")
      assert to == ~p"/users/log-in"
    end
  end

  describe "invitacion directa" do
    setup %{conn: conn} do
      creator = AccountsFixtures.user_fixture()
      group = group_fixture(creator, name: "Cena invisible")
      invited = AccountsFixtures.user_fixture()
      invite_member(group, invited.email)

      %{conn: conn, creator: creator, group: group, invited: invited}
    end

    test "el invitado ve la tarjeta, no el lobby, y acepta sin autoaceptar", %{
      conn: conn,
      group: group,
      invited: invited
    } do
      conn = log_in_user(conn, invited)

      {:ok, view, _html} = live(conn, ~p"/groups/#{group.id}")

      assert has_element?(view, "#invitation-card")
      assert has_element?(view, "#invitation-accept")
      assert has_element?(view, "#invitation-reject")
      refute has_element?(view, "#roster")

      view |> element("#invitation-accept") |> render_click()

      assert reload_membership(membership_of!(group, invited.email).id).status == "aceptada"
      assert has_element?(view, "#roster")
    end

    test "con la tarjeta abierta, un cambio en el grupo no la rompe", %{
      conn: conn,
      creator: creator,
      group: group,
      invited: invited
    } do
      {:ok, view, _html} = live(log_in_user(conn, invited), ~p"/groups/#{group.id}")
      assert has_element?(view, "#invitation-card")

      {:ok, _} =
        QuienEsMiAmigoInvisible.Groups.update_group(scope(creator), group.id, %{
          "name" => "Cena renovada"
        })

      assert has_element?(view, "#invitation-card", "Cena renovada")
    end

    test "rechazar desde el enlace directo devuelve al dashboard", %{
      conn: conn,
      group: group,
      invited: invited
    } do
      conn = log_in_user(conn, invited)

      {:ok, view, _html} = live(conn, ~p"/groups/#{group.id}")

      view |> element("#invitation-reject") |> render_click()

      assert_redirect(view, ~p"/dashboard")
      assert reload_membership(membership_of!(group, invited.email).id).status == "rechazada"
    end
  end

  describe "permiso para invitar" do
    setup %{conn: conn} do
      creator = AccountsFixtures.user_fixture()
      group = group_fixture(creator, name: "Cena con ayudante")

      %{user: member_user, membership: membership} =
        add_member(group, "ayudante-#{System.unique_integer([:positive])}@example.com")

      %{
        conn: log_in_user(conn, creator),
        group: group,
        member_user: member_user,
        membership: membership
      }
    end

    test "otorgar y retirar desde el roster", %{conn: conn, group: group, membership: membership} do
      {:ok, view, _html} = live(conn, ~p"/groups/#{group.id}")

      view |> element("#invite-rights-#{membership.id}") |> render_click()
      assert render(view) =~ "Ya puede invitar"
      assert has_element?(view, "#invite-rights-#{membership.id}", "Quitar invitación")

      view |> element("#invite-rights-#{membership.id}") |> render_click()
      assert render(view) =~ "Ya no puede invitar"
    end

    test "el miembro con permiso invita pero no expulsa", %{
      conn: conn,
      group: group,
      member_user: member_user,
      membership: membership
    } do
      {:ok, creator_view, _html} = live(conn, ~p"/groups/#{group.id}")
      creator_view |> element("#invite-rights-#{membership.id}") |> render_click()

      conn = log_in_user(conn, member_user)
      {:ok, view, _html} = live(conn, ~p"/groups/#{group.id}")

      assert has_element?(view, "#invite-form")
      assert render(view) =~ "Tienes permiso para invitar"
      refute has_element?(view, "#roster button")
      refute has_element?(view, "#draw-panel")

      email = "invitado-#{System.unique_integer([:positive])}@example.com"

      view
      |> element("#invite-form")
      |> render_submit(%{"invite" => %{"emails" => email, "resend" => "false"}})

      assert membership_of!(group, email)
    end

    test "sin permiso no hay formulario", %{conn: conn, group: group, member_user: member_user} do
      conn = log_in_user(conn, member_user)
      {:ok, view, _html} = live(conn, ~p"/groups/#{group.id}")

      refute has_element?(view, "#invite-form")
    end

    test "el miembro con permiso quita un pendiente pero no ve expulsar", %{
      conn: conn,
      group: group,
      member_user: member_user,
      membership: membership
    } do
      segundo = add_member(group, "segundo-#{System.unique_integer([:positive])}@example.com")
      pending = invite_member(group, "pend-#{System.unique_integer([:positive])}@example.com")

      {:ok, creator_view, _html} = live(conn, ~p"/groups/#{group.id}")
      creator_view |> element("#invite-rights-#{membership.id}") |> render_click()

      conn = log_in_user(conn, member_user)
      {:ok, view, _html} = live(conn, ~p"/groups/#{group.id}")

      assert has_element?(view, "#expel-#{pending.id}")
      refute has_element?(view, "#expel-#{segundo.membership.id}")
      refute has_element?(view, "#invite-rights-#{segundo.membership.id}")

      view |> element("#expel-#{pending.id}") |> render_click()
      assert has_element?(view, "#confirm-expel")
      view |> element("#confirm-accept") |> render_click()

      assert reload_membership(pending.id).status == "expulsada"
    end
  end

  describe "lobby del creador" do
    setup %{conn: conn} do
      creator = AccountsFixtures.user_fixture()
      setup = group_with_members(creator, 2, %{name: "Lobby de prueba"})

      %{
        conn: log_in_user(conn, creator),
        creator: creator,
        group: setup.group,
        members: setup.members
      }
    end

    test "invita una lista separada por comas y saltos", %{conn: conn, group: group} do
      {:ok, view, _html} = live(conn, ~p"/groups/#{group.id}")

      email_a = "amigo-#{System.unique_integer()}@example.com"
      email_b = "amiga-#{System.unique_integer()}@example.com"

      view
      |> element("#invite-form")
      |> render_submit(%{
        "invite" => %{"emails" => "#{email_a},\n#{email_b}", "resend" => "false"}
      })

      html = render(view)

      assert html =~ mask_local(email_a)
      assert membership_of!(group, email_a)
      assert membership_of!(group, email_b)
    end

    test "invitar a una cuenta existente también le envía el email", %{
      conn: conn,
      group: group
    } do
      invitee = AccountsFixtures.user_fixture()
      {:ok, view, _html} = live(conn, ~p"/groups/#{group.id}")

      view
      |> element("#invite-form")
      |> render_submit(%{"invite" => %{"emails" => invitee.email, "resend" => "false"}})

      membership = membership_of!(group, invitee.email)

      assert Enum.any?(
               notifications_of(group.id, "invitation"),
               &(&1.membership_id == membership.id)
             )

      # El campo de chips se vacía tras invitar.
      assert_push_event(view, "invite:sent", %{})
    end

    test "el campo de chips sugiere los emails que ya invitaste en otros grupos", %{
      conn: conn,
      creator: creator,
      group: group
    } do
      other = group_fixture(creator, name: "Otro año")

      {:ok, _} =
        QuienEsMiAmigoInvisible.Groups.invite(scope(creator), other.id, ["primo@example.com"])

      {:ok, view, _html} = live(conn, ~p"/groups/#{group.id}")

      assert has_element?(view, "#invite-emails[phx-hook=EmailChips]")
      assert has_element?(view, ~s(#invite-emails[data-contacts*="primo@example.com"]))
      assert has_element?(view, ~s(#invite-emails input[type=hidden][name="invite[emails]"]))
    end

    test "crear, ver y cambiar el enlace de invitación", %{conn: conn, group: group} do
      {:ok, view, _html} = live(conn, ~p"/groups/#{group.id}")

      refute has_element?(view, "#invite-link-url")
      view |> element("#invite-link-create") |> render_click()

      assert has_element?(view, "#invite-link-share[phx-hook=ShareLink]")

      [url] =
        view
        |> element("#invite-link-url")
        |> render()
        |> then(&Regex.run(~r{value="([^"]+)"}, &1, capture: :all_but_first))

      assert url =~ "/join/"
      assert has_element?(view, ~s(#invite-link-whatsapp[href^="https://wa.me/?text="]))

      # La imagen de vista previa se dibuja en el navegador y se sube con
      # la clave de lo que enseña; otra clave no se acepta.
      key =
        view
        |> element("#invite-link-image")
        |> render()
        |> then(&Regex.run(~r{data-key="([^"]+)"}, &1, capture: :all_but_first))
        |> hd()

      png =
        <<137, 80, 78, 71, 13, 10, 26, 10, 13::32, "IHDR", 1200::32, 630::32, 8, 6, 0, 0, 0,
          0::32>>

      render_hook(view, "invite-link:image", %{"png" => Base.encode64(png), "key" => "otra"})
      assert_reply(view, %{ok: false})
      render_hook(view, "invite-link:image", %{"png" => Base.encode64(png), "key" => key})
      assert_reply(view, %{ok: true})
      assert has_element?(view, ~s(#invite-link-image[data-stored-key="#{key}"]))

      view |> element("#invite-link-reset") |> render_click()
      refute has_element?(view, ~s(#invite-link-url[value="#{url}"]))
      assert has_element?(view, "#invite-link-url")
    end

    test "emails invalidos se rechazan con lista visible", %{conn: conn, group: group} do
      {:ok, view, _html} = live(conn, ~p"/groups/#{group.id}")

      html =
        view
        |> element("#invite-form")
        |> render_submit(%{"invite" => %{"emails" => "no-es-email", "resend" => "false"}})

      assert html =~ "no parecen válidos"
      assert html =~ "no-es-email"
    end

    test "el roster enmascara emails pendientes incluso para el creador", %{
      conn: conn,
      group: group,
      members: [member]
    } do
      pending_email = "pendiente-#{System.unique_integer()}@example.com"
      invite_member(group, pending_email)

      {:ok, _view, html} = live(conn, ~p"/groups/#{group.id}")

      refute html =~ pending_email
      assert html =~ mask_local(pending_email)
      assert html =~ member.user.name
    end

    test "expulsa a un pendiente con confirmacion", %{conn: conn, group: group} do
      pending_email = "pendiente-#{System.unique_integer()}@example.com"
      pending = invite_member(group, pending_email)

      {:ok, view, _html} = live(conn, ~p"/groups/#{group.id}")

      view |> element("#expel-#{pending.id}") |> render_click()
      assert has_element?(view, "#confirm-expel")

      view |> element("#confirm-accept") |> render_click()

      assert reload_membership(pending.id).status == "expulsada"
    end

    test "expulsa a un aceptado pre-sorteo", %{conn: conn, group: group, members: [member]} do
      {:ok, view, _html} = live(conn, ~p"/groups/#{group.id}")

      view |> element("#expel-#{member.membership.id}") |> render_click()
      view |> element("#confirm-accept") |> render_click()

      assert reload_membership(member.membership.id).status == "expulsada"
    end

    test "reenviar a un pendiente re-encola la notificacion", %{conn: conn, group: group} do
      pending_email = "pendiente-#{System.unique_integer()}@example.com"
      pending = invite_member(group, pending_email)

      {:ok, view, _html} = live(conn, ~p"/groups/#{group.id}")

      view
      |> element("#invite-form")
      |> render_submit(%{"invite" => %{"emails" => pending_email, "resend" => "true"}})

      pending_notifs =
        Enum.count(notifications_of(group.id, "invitation"), &(&1.membership_id == pending.id))

      assert pending_notifs == 2
    end

    test "los textarea del lobby tienen etiqueta accesible", %{conn: conn, group: group} do
      {:ok, view, _html} = live(conn, ~p"/groups/#{group.id}")

      assert has_element?(view, "#invite-form label", "Emails para invitar")
    end
  end

  describe "bloqueos" do
    setup %{conn: conn} do
      creator = AccountsFixtures.user_fixture()
      setup = group_with_members(creator, 3, %{name: "Bloqueos SA"})

      %{
        conn: log_in_user(conn, creator),
        creator: creator,
        group: setup.group,
        members: setup.members
      }
    end

    test "crea un bloqueo direccional y aparece en la lista", %{
      conn: conn,
      group: group,
      members: [a, b]
    } do
      {:ok, view, _html} = live(conn, ~p"/groups/#{group.id}")

      view
      |> element("#exclusion-form")
      |> render_submit(%{
        "exclusion" => %{
          "giver_membership_id" => a.membership.id,
          "receiver_membership_id" => b.membership.id
        }
      })

      html = render(view)
      assert html =~ "no regala a"
      assert html =~ a.user.name
      assert html =~ b.user.name
    end

    test "A a A se rechaza con mensaje amable", %{conn: conn, group: group, members: [a | _]} do
      {:ok, view, _html} = live(conn, ~p"/groups/#{group.id}")

      html =
        view
        |> element("#exclusion-form")
        |> render_submit(%{
          "exclusion" => %{
            "giver_membership_id" => a.membership.id,
            "receiver_membership_id" => a.membership.id
          }
        })

      assert html =~ "No puedes bloquear a una persona consigo misma"
    end

    test "borra un bloqueo", %{conn: conn, group: group, creator: creator, members: [a, b]} do
      exclusion =
        exclusion_fixture(group, creator, membership_of!(group, a.user.email), b.membership)

      {:ok, view, _html} = live(conn, ~p"/groups/#{group.id}")

      view |> element("#delete-exclusion-#{exclusion.id}") |> render_click()

      {:ok, view_data} = Groups.get_group_view(scope(creator), group.id)
      refute Enum.any?(view_data.exclusions, &(&1.id == exclusion.id))
    end
  end

  describe "sorteo" do
    setup %{conn: conn} do
      creator = AccountsFixtures.user_fixture()
      setup = group_with_members(creator, 4, %{name: "Sorteo Flow"})

      %{
        conn: log_in_user(conn, creator),
        creator: creator,
        group: setup.group,
        members: setup.members
      }
    end

    test "con menos de 3 aceptados el motivo es visible", %{conn: conn} do
      solo = AccountsFixtures.user_fixture()
      lonely = group_fixture(solo, name: "Solo tu")

      conn = log_in_user(conn, solo)

      {:ok, view, html} = live(conn, ~p"/groups/#{lonely.id}")

      assert html =~ expected_error(:min_members)
      assert has_element?(view, "#draw-button[disabled]")
    end

    test "con pendientes muestra motivo y el servidor impide el sorteo forzado", %{
      conn: conn,
      group: group
    } do
      invite_member(group, "tardy-#{System.unique_integer()}@example.com")

      {:ok, view, html} = live(conn, ~p"/groups/#{group.id}")

      assert html =~ expected_error(:pending_invites)
      assert has_element?(view, "#draw-button[disabled]")

      # Intento forzado saltando el botón deshabilitado: el servidor pide
      # confirmación en dos pasos y el dominio rechaza sin sorteo parcial.
      render_click(view, "draw")
      view |> element("#confirm-accept") |> render_click()

      assert reload_group(group.id).status == "invitando"
      assert render(view) =~ expected_error(:pending_invites)
    end

    test "lo que haga otra persona no cierra el diálogo abierto", %{
      conn: conn,
      creator: creator,
      group: group
    } do
      {:ok, view, _html} = live(conn, ~p"/groups/#{group.id}")
      view |> element("#draw-button") |> render_click()
      assert has_element?(view, "#confirm-draw")

      # El grupo cambia desde fuera (aquí: el creador en otra pestaña).
      {:ok, _} =
        QuienEsMiAmigoInvisible.Groups.update_group(scope(creator), group.id, %{
          "name" => "Sorteo renombrado"
        })

      assert has_element?(view, "h1", "Sorteo renombrado")
      assert has_element?(view, "#confirm-draw")
    end

    test "sorteo en dos pasos con confirmacion de servidor y vista post-sorteo", %{
      conn: conn,
      group: group
    } do
      {:ok, view, _html} = live(conn, ~p"/groups/#{group.id}")

      refute has_element?(view, "#confirm-draw")

      view |> element("#draw-button") |> render_click()

      assert has_element?(view, "#confirm-draw")
      assert has_element?(view, "#confirm-accept")

      view |> element("#confirm-accept") |> render_click()

      assert has_element?(view, "#conversations")
      assert has_element?(view, "#conversation-giving")
      assert has_element?(view, "#conversation-receiving")
      assert reload_group(group.id).status == "sorteado"
    end

    test "bloqueos imposibles muestran pista accionable", %{
      conn: conn,
      group: group,
      creator: creator,
      members: members
    } do
      creator_membership = membership_of!(group, creator.email)

      Enum.each(members, fn m ->
        exclusion_fixture(group, creator, creator_membership, m.membership)
      end)

      {:ok, _view, html} = live(conn, ~p"/groups/#{group.id}")

      assert html =~ "Sorteo imposible con estos bloqueos"
      assert html =~ "Prueba a quitar algún bloqueo"
    end
  end

  describe "post-sorteo" do
    setup %{conn: conn} do
      creator = AccountsFixtures.user_fixture()

      setup =
        drawn_group(creator, 4, %{
          name: "Post party",
          date_enabled: true,
          exchange_date: ~D[2026-12-24]
        })

      %{
        conn: log_in_user(conn, creator),
        creator: creator,
        setup: setup,
        group: setup.group
      }
    end

    test "el creador edita fecha y se anuncia en el chat", %{conn: conn, setup: setup} do
      {:ok, view, _html} = live(conn, ~p"/groups/#{setup.group.id}/edit")

      assert has_element?(view, "#group-edit-form")
      assert render(view) =~ "solo se puede cambiar la fecha y el lugar"

      view
      |> element("#group-edit-form")
      |> render_submit(%{
        "group" => %{"exchange_date" => "2026-12-31", "exchange_place" => "En la playa"}
      })

      assert_redirect(view, ~p"/groups/#{setup.group.id}")

      conversation = conversation_of!(setup.creator.membership.id)

      assert {:ok, %{messages: messages}} =
               Groups.list_messages(scope(setup.creator.user), conversation.id)

      assert Enum.any?(
               messages,
               &(&1.role == "system" and
                   String.contains?(&1.body, "La fecha/lugar de entrega ha cambiado"))
             )
    end

    test "transfiere la corona con confirmacion", %{conn: conn, setup: setup} do
      member = hd(setup.members)

      {:ok, view, _html} = live(conn, ~p"/groups/#{setup.group.id}")

      view
      |> element("#transfer-form")
      |> render_submit(%{"transfer" => %{"to_membership_id" => member.membership.id}})

      assert has_element?(view, "#confirm-transfer")

      view |> element("#confirm-accept") |> render_click()

      assert reload_group(setup.group.id).creator_user_id == member.user.id
    end

    test "archiva con confirmacion y muestra banner de archivado", %{conn: conn, setup: setup} do
      {:ok, view, _html} = live(conn, ~p"/groups/#{setup.group.id}")

      view |> element("#archive-button") |> render_click()
      assert has_element?(view, "#confirm-archive")
      view |> element("#confirm-accept") |> render_click()

      assert has_element?(view, "#archived-banner")
    end

    test "no aparece boton de cancelar tras el sorteo", %{conn: conn, setup: setup} do
      {:ok, view, html} = live(conn, ~p"/groups/#{setup.group.id}")

      refute has_element?(view, "#cancel-group-button")
      refute html =~ "Cancelar grupo"
    end
  end

  describe "salidas y expulsiones post sorteo" do
    setup %{conn: conn} do
      creator = AccountsFixtures.user_fixture()
      setup = drawn_group(creator, 3, %{name: "Cadena rota"})

      %{
        conn: conn,
        creator: creator,
        setup: setup,
        group: setup.group,
        member: hd(setup.members)
      }
    end

    test "abandonar con 3 restantes exige casilla extra 3 a 2", %{
      conn: conn,
      group: group,
      member: member
    } do
      conn = log_in_user(conn, member.user)

      {:ok, view, _html} = live(conn, ~p"/groups/#{group.id}")

      view |> element("#leave-button") |> render_click()
      assert has_element?(view, "#confirm-leave")

      view |> element("#confirm-accept") |> render_click()

      assert has_element?(view, "#confirm-two-left")
      assert has_element?(view, "#confirm-accept[disabled]")
      assert reload_membership(member.membership.id).status == "aceptada"

      view |> element("#confirm-two-left") |> render_click()
      refute has_element?(view, "#confirm-accept[disabled]")

      view |> element("#confirm-accept") |> render_click()

      assert_redirect(view, ~p"/dashboard")
      assert reload_membership(member.membership.id).status == "salido"
    end

    test "la conversacion del que se va queda como solo lectura para el otro lado", %{
      conn: conn,
      group: group,
      member: member
    } do
      # Conversación donde el miembro que se va es el receptor: el giver
      # sigue en el grupo y verá la conversación cerrada.
      conversation =
        Repo.one(
          from c in QuienEsMiAmigoInvisible.Groups.Conversation,
            where: c.receiver_membership_id == ^member.membership.id and c.status == "active"
        )

      giver_membership = reload_membership(conversation.giver_membership_id)

      {:ok, view, _html} =
        conn
        |> log_in_user(Repo.get!(User, giver_membership.user_id))
        |> then(&live(&1, ~p"/conversations/#{conversation.id}"))

      assert has_element?(view, "#message-form")

      Groups.leave_group(scope(member.user), group.id, confirm_two_left: true)

      send(view.pid, {:groups, :conversation_updated, group.id, %{}})

      render(view)
      assert has_element?(view, "#conversation-closed")
      refute has_element?(view, "#message-form")
    end

    test "el creador marca abandono desde el roster post-sorteo (3 a 2)", %{
      conn: conn,
      creator: creator,
      group: group,
      member: member
    } do
      conn = log_in_user(conn, creator)

      {:ok, view, html} = live(conn, ~p"/groups/#{group.id}")

      assert html =~ "Marcar abandono"
      assert has_element?(view, "#expel-#{member.membership.id}")

      view |> element("#expel-#{member.membership.id}") |> render_click()

      assert has_element?(view, "#confirm-expel")
      assert render(view) =~ "¿Marcar el abandono?"

      view |> element("#confirm-accept") |> render_click()

      assert has_element?(view, "#confirm-two-left")
      assert has_element?(view, "#confirm-accept[disabled]")
      assert reload_membership(member.membership.id).status == "aceptada"

      view |> element("#confirm-two-left") |> render_click()
      view |> element("#confirm-accept") |> render_click()

      assert reload_membership(member.membership.id).status == "expulsada"
      refute has_element?(view, "#expel-#{member.membership.id}")
    end

    test "marcar abandono con 5 no exige la casilla 3 a 2", %{conn: _conn} do
      creator = AccountsFixtures.user_fixture()
      setup = drawn_group(creator, 5, %{name: "Cadena larga"})
      group = setup.group
      [leaver | _] = setup.members

      {:ok, view, _html} =
        Phoenix.ConnTest.build_conn()
        |> log_in_user(creator)
        |> then(&live(&1, ~p"/groups/#{group.id}"))

      view |> element("#expel-#{leaver.membership.id}") |> render_click()
      view |> element("#confirm-accept") |> render_click()

      refute has_element?(view, "#confirm-two-left")
      assert reload_membership(leaver.membership.id).status == "expulsada"
    end

    test "un expulsado con socket abierto pierde el acceso al vuelo", %{
      conn: conn,
      group: group,
      member: member,
      creator: creator
    } do
      {:ok, view, _html} =
        conn |> log_in_user(member.user) |> then(&live(&1, ~p"/groups/#{group.id}"))

      assert has_element?(view, "#group-header")

      Groups.remove_member(scope(creator), group.id, member.membership.id, confirm_two_left: true)

      assert_redirect(view, ~p"/dashboard")
      assert reload_membership(member.membership.id).status == "expulsada"
    end

    test "eventos forjados no crashean la vista", %{conn: conn, group: group, member: member} do
      {:ok, view, _html} =
        conn |> log_in_user(member.user) |> then(&live(&1, ~p"/groups/#{group.id}"))

      send(view.pid, {:groups, :totally_faked, group.id, %{evil: "payload"}})
      send(view.pid, {:groups, :group_updated, "otro-grupo", %{}})

      assert render(view) =~ group.name
    end
  end

  describe "cancelar grupo" do
    setup %{conn: conn} do
      creator = AccountsFixtures.user_fixture()
      group = group_fixture(creator, name: "Effimero")

      %{conn: log_in_user(conn, creator), creator: creator, group: group}
    end

    test "cancelar con confirmacion y ver banner", %{conn: conn, group: group} do
      {:ok, view, _html} = live(conn, ~p"/groups/#{group.id}")

      view |> element("#cancel-group-button") |> render_click()
      assert has_element?(view, "#confirm-cancel_group")

      view |> element("#confirm-accept") |> render_click()

      assert has_element?(view, "#cancelled-banner")
      assert reload_group(group.id).status == "cancelado"
    end

    test "la confirmacion es un modal que se descarta sin cancelar", %{
      conn: conn,
      group: group
    } do
      {:ok, view, _html} = live(conn, ~p"/groups/#{group.id}")

      view |> element("#cancel-group-button") |> render_click()

      assert has_element?(view, "#confirm-cancel_group-overlay")
      assert has_element?(view, "#confirm-cancel_group[role='dialog']")

      view |> element("#confirm-dismiss") |> render_click()

      refute has_element?(view, "#confirm-cancel_group")
      assert reload_group(group.id).status == "invitando"
    end
  end

  describe "wishlist" do
    setup %{conn: conn} do
      creator = AccountsFixtures.user_fixture()
      group = group_fixture(creator, %{name: "Deseos", wishlist_enabled: true})
      member = AccountsFixtures.user_fixture()
      invite_member(group, member.email)

      %{conn: log_in_user(conn, creator), creator: creator, group: group, member: member}
    end

    test "el invitado la edita tras aceptar", %{conn: conn, group: group, member: member} do
      conn = log_in_user(conn, member)
      membership = membership_of!(group, member.email)

      {:ok, view, _html} = live(conn, ~p"/groups/#{group.id}")

      refute has_element?(view, "#wishlist-form")

      view |> element("#invitation-accept") |> render_click()
      assert has_element?(view, "#wishlist-form")

      view
      |> element("#wishlist-form")
      |> render_submit(%{"wishlist" => %{"wishlist" => "Talla M y café rico"}})

      assert reload_membership(membership.id).wishlist == "Talla M y café rico"
    end

    test "no aparece si el creador la desactiva", %{conn: conn, group: group, creator: creator} do
      Groups.update_group(scope(creator), group.id, %{"wishlist_enabled" => "false"})

      {:ok, view, _html} = live(conn, ~p"/groups/#{group.id}")

      refute has_element?(view, "#wishlist-form")
    end

    test "el textarea de wishlist tiene etiqueta accesible", %{conn: conn, group: group} do
      {:ok, view, _html} = live(conn, ~p"/groups/#{group.id}")

      assert has_element?(view, "#wishlist-form label", "Tus ideas de regalo")
    end
  end
end
