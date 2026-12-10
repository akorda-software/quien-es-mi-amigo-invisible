defmodule QuienEsMiAmigoInvisibleWeb.QuickDrawLiveTest do
  use QuienEsMiAmigoInvisibleWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Ecto.Query, only: [from: 2]

  alias QuienEsMiAmigoInvisible.QuickDraws

  defp create_draw!(attrs \\ %{}) do
    {:ok, %{draw: draw, admin_key: key}} =
      QuickDraws.create_draw(
        Map.merge(
          %{
            "name" => "Cena de Navidad",
            "participants" => ~w(Ana Bruno Carla Dani),
            "budget_amount" => "20",
            "budget_currency" => "EUR",
            "notes" => "Nada de calcetines"
          },
          attrs
        )
      )

    %{draw: draw, admin_key: key, public: QuickDraws.get_public(draw.slug)}
  end

  defp participant(public, name), do: Enum.find(public.participants, &(&1.name == name))

  describe "crear" do
    defp fill_people(view, names) do
      view
      |> element("#quick-people-form")
      |> render_change(%{"quick_draw" => %{"participants" => names}})
    end

    test "asistente de tres pasos: personas, bloqueos y detalles", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/sorteo-rapido")
      assert has_element?(view, "#quick-card-1")
      assert has_element?(view, "#quick-person-2")

      # Se pueden añadir casillas y pegar varios nombres en una.
      view |> element("#quick-person-add") |> render_click()
      assert has_element?(view, "#quick-person-3")

      fill_people(view, ["Ana", "Bruno, Carla", "", "Dani"])
      assert has_element?(view, "#quick-people-count", "4 personas")

      view |> element("#quick-next-1") |> render_click()
      assert has_element?(view, "#quick-card-2")
      assert has_element?(view, "#quick-blocks-empty")

      # Bloqueo en los dos sentidos por defecto.
      view |> element("#quick-block-add") |> render_click()
      assert has_element?(view, "#quick-block-0-both[checked]")
      assert has_element?(view, "#quick-block-0-giver option[value='Carla']")

      view
      |> element("#quick-blocks-form")
      |> render_change(%{
        "quick_draw" => %{
          "exclusions" => %{"0" => %{"giver" => "Ana", "receiver" => "Bruno", "both" => "true"}}
        }
      })

      assert has_element?(view, "#quick-blocks-ok")
      view |> element("#quick-next-2") |> render_click()
      assert has_element?(view, "#quick-card-3")

      view
      |> form("#quick-draw-form", quick_draw: %{name: "Amigos", budget_amount: "20"})
      |> render_submit()

      {path, flash} = assert_redirect(view)
      assert [_, slug, key] = Regex.run(~r{^/s/([^#]+)#org=(.+)$}, path)
      assert QuickDraws.admin?(slug, key)
      assert flash["info"] =~ "Sorteo hecho"

      public = QuickDraws.get_public(slug)
      assert Enum.map(public.participants, & &1.name) == ~w(Ana Bruno Carla Dani)
      assert Decimal.equal?(public.budget_amount, 20)
    end

    test "no deja avanzar con nombres repetidos o pocos", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/quick-draw")

      view |> element("#quick-next-1") |> render_click()
      assert has_element?(view, "#quick-step-error")
      assert has_element?(view, "#quick-card-1")

      fill_people(view, ["Ana", "ana", "Bruno"])
      view |> element("#quick-next-1") |> render_click()
      assert has_element?(view, "#quick-step-error", "repetido")
      assert has_element?(view, "#quick-card-1")
    end

    test "avisa en vivo si los bloqueos hacen imposible el sorteo", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/sorteo-rapido")
      fill_people(view, ~w(Ana Bruno Carla))
      view |> element("#quick-next-1") |> render_click()
      view |> element("#quick-block-add") |> render_click()

      view
      |> element("#quick-blocks-form")
      |> render_change(%{
        "quick_draw" => %{
          "exclusions" => %{"0" => %{"giver" => "Ana", "receiver" => "Bruno", "both" => "true"}}
        }
      })

      assert has_element?(view, "#quick-step-error", "no hay forma de sortear")
      view |> element("#quick-next-2") |> render_click()
      assert has_element?(view, "#quick-card-2")

      # Quitándolo, se puede seguir; y se vuelve atrás sin perder nada.
      view |> element("#quick-block-remove-0") |> render_click()
      view |> element("#quick-next-2") |> render_click()
      assert has_element?(view, "#quick-card-3")
      view |> element("#quick-back-3") |> render_click()
      view |> element("#quick-back-2") |> render_click()
      assert has_element?(view, "#quick-person-2[value='Carla']")
    end

    test "límite de sorteos por conexión", %{conn: conn} do
      ip = "203.0.113.#{System.unique_integer([:positive]) |> rem(250)}"
      key = QuienEsMiAmigoInvisibleWeb.ClientIp.key(ip)

      for _ <- 1..10 do
        {:ok, _} =
          QuickDraws.create_draw(%{"name" => "Grupo", "participants" => ~w(A B C)},
            client_key: key
          )
      end

      conn = Plug.Conn.put_req_header(conn, "cf-connecting-ip", ip)
      {:ok, view, _html} = live(conn, ~p"/sorteo-rapido")
      fill_people(view, ~w(Ana Bruno Carla))
      view |> element("#quick-next-1") |> render_click()
      view |> element("#quick-next-2") |> render_click()

      html =
        view
        |> form("#quick-draw-form", quick_draw: %{name: "Amigos"})
        |> render_submit()

      assert html =~ "muchos sorteos"
    end
  end

  describe "tus sorteos en este dispositivo" do
    test "lista los sorteos guardados y pide olvidar los borrados", %{conn: conn} do
      %{draw: old} = create_draw!(%{"name" => "Oficina"})
      %{draw: new} = create_draw!(%{"name" => "Familia"})
      {:ok, view, _html} = live(conn, ~p"/sorteo-rapido")

      assert has_element?(view, "#quick-mine[hidden]")

      view
      |> element("#quick-mine")
      |> render_hook("my_draws", %{
        "draws" => [
          %{"slug" => old.slug, "me" => true, "org" => false, "seen" => 1},
          %{"slug" => "borrado", "me" => true, "org" => false, "seen" => 3},
          %{"slug" => new.slug, "me" => false, "org" => true, "seen" => 2},
          "basura"
        ]
      })

      assert_reply view, %{gone: ["borrado"]}
      refute has_element?(view, "#quick-mine[hidden]")
      assert has_element?(view, "#quick-mine-#{old.slug} a[href='/s/#{old.slug}']", "Oficina")
      assert has_element?(view, "#quick-mine-#{new.slug} .quick-mine__tag.is-org")
      assert has_element?(view, "#quick-mine-#{old.slug} .quick-mine__tag.is-done")
      refute has_element?(view, "#quick-mine-borrado")

      # El más reciente primero.
      ids =
        view
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.query("#quick-mine-list > li")
        |> LazyHTML.attribute("id")

      assert ids == ["quick-mine-#{new.slug}", "quick-mine-#{old.slug}"]
    end

    test "se esconde fuera del primer paso", %{conn: conn} do
      %{draw: draw} = create_draw!()
      {:ok, view, _html} = live(conn, ~p"/sorteo-rapido")

      view
      |> element("#quick-mine")
      |> render_hook("my_draws", %{"draws" => [%{"slug" => draw.slug}]})

      refute has_element?(view, "#quick-mine[hidden]")

      view
      |> form("#quick-people-form", quick_draw: %{participants: ~w(Ana Bruno Carla)})
      |> render_change()

      view |> element("#quick-next-1") |> render_click()
      assert has_element?(view, "#quick-mine[hidden]")
    end
  end

  describe "página pública" do
    setup do
      create_draw!()
    end

    test "muestra los datos y nunca las parejas", %{conn: conn, draw: draw} do
      {:ok, view, html} = live(conn, ~p"/s/#{draw.slug}")

      assert has_element?(view, "#quick-draw-header", "Cena de Navidad")
      assert has_element?(view, "#quick-draw-budget", "20 EUR")
      assert has_element?(view, "#quick-draw-notes", "Nada de calcetines")
      assert has_element?(view, "#quick-shop-originals[href^='https://www.amazon.es/s?']")
      assert has_element?(view, "#quick-shop-originals[href*='p_36%3A1000-2000']")
      assert has_element?(view, "#quick-shop-books[rel='sponsored noopener']")
      assert has_element?(view, "#quick-start")
      assert has_element?(view, "#quick-invite[data-url$='/s/#{draw.slug}'] #quick-invite-share")
      refute has_element?(view, "#quick-admin")
      refute html =~ "receiver"
    end

    test "eliges nombre, confirmas y se descubre una sola vez", %{
      conn: conn,
      draw: draw,
      public: public
    } do
      ana = participant(public, "Ana")
      {:ok, view, _html} = live(conn, ~p"/s/#{draw.slug}")

      view |> element("#quick-start") |> render_click()
      assert has_element?(view, "#quick-sheet")
      refute has_element?(view, "#quick-confirm-yes")

      view |> element("#quick-pick-#{ana.id}") |> render_click()
      assert has_element?(view, "#quick-confirm", "Ana")
      assert has_element?(view, "#quick-pick-#{ana.id}.is-picked")

      view |> element("#quick-confirm-yes") |> render_click()
      refute has_element?(view, "#quick-sheet")
      assert has_element?(view, "#quick-reveal")
      refute has_element?(view, "#quick-start")

      receiver =
        view
        |> element("#quick-receiver")
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.text()
        |> String.trim()

      assert receiver in ~w(Bruno Carla Dani)
      assert_push_event(view, "quick:store", %{kind: "me", value: secret})
      assert {:ok, %{receiver: ^receiver}} = QuickDraws.restore(draw.slug, secret)

      # Otra persona ve el nombre como descubierto y no lo puede elegir.
      {:ok, other, _html} = live(build_conn(), ~p"/s/#{draw.slug}")
      other |> element("#quick-start") |> render_click()
      assert has_element?(other, "#quick-pick-#{ana.id}[disabled]")
      assert has_element?(other, "#quick-claimed-count", "1 de 4")
    end

    test "con la clave guardada vuelve a enseñarlo tapado", %{
      conn: conn,
      draw: draw,
      public: public
    } do
      {:ok, %{secret: secret, receiver: receiver}} =
        QuickDraws.claim(draw.slug, participant(public, "Bruno").id)

      {:ok, view, _html} = live(conn, ~p"/s/#{draw.slug}")
      render_hook(view, "keys", %{"me" => secret, "org" => nil})

      assert has_element?(view, "#quick-reveal.is-covered")
      assert has_element?(view, "#quick-receiver", receiver)
      assert has_element?(view, "#quick-me-link-url")
    end

    test "lista de deseos: la escribes tras descubrir y quien te regala la ve al momento", %{
      conn: conn,
      draw: draw,
      public: public
    } do
      ana = participant(public, "Ana")
      {:ok, %{secret: ana_secret}} = QuickDraws.claim(draw.slug, ana.id)

      giver_id =
        QuienEsMiAmigoInvisible.Repo.one!(
          from p in QuienEsMiAmigoInvisible.QuickDraws.Participant,
            where: p.receiver_id == ^ana.id,
            select: p.id
        )

      {:ok, %{secret: giver_secret}} = QuickDraws.claim(draw.slug, giver_id)

      {:ok, giver_view, _html} = live(build_conn(), ~p"/s/#{draw.slug}")
      render_hook(giver_view, "keys", %{"me" => giver_secret})
      assert has_element?(giver_view, "#quick-receiver-wishlist-empty")

      {:ok, view, _html} = live(conn, ~p"/s/#{draw.slug}")
      render_hook(view, "keys", %{"me" => ana_secret})
      assert has_element?(view, "#quick-wishlist-form")

      view
      |> form("#quick-wishlist-form", wishlist: %{wishlist: "Un libro de cocina"})
      |> render_change()

      assert has_element?(view, "#quick-wishlist-status", "Sin guardar")

      view
      |> form("#quick-wishlist-form", wishlist: %{wishlist: "Un libro de cocina"})
      |> render_submit()

      assert has_element?(view, "#quick-wishlist-status", "Guardada")
      assert has_element?(giver_view, "#quick-receiver-wishlist", "Un libro de cocina")

      # La propia no aparece como «lo que le haría ilusión» de nadie más.
      refute has_element?(view, "#quick-receiver-wishlist", "Un libro de cocina")
    end

    test "una clave que ya no vale se olvida", %{conn: conn, draw: draw} do
      {:ok, view, _html} = live(conn, ~p"/s/#{draw.slug}")
      render_hook(view, "keys", %{"me" => "falsa", "org" => "falsa"})

      assert_push_event(view, "quick:forget", %{kind: "me"})
      assert_push_event(view, "quick:forget", %{kind: "org"})
      refute has_element?(view, "#quick-reveal")
      refute has_element?(view, "#quick-admin")
    end

    test "si otro lo descubre mientras eliges, se desmarca al momento", %{
      conn: conn,
      draw: draw,
      public: public
    } do
      carla = participant(public, "Carla")
      {:ok, view, _html} = live(conn, ~p"/s/#{draw.slug}")

      view |> element("#quick-start") |> render_click()
      view |> element("#quick-pick-#{carla.id}") |> render_click()
      {:ok, _} = QuickDraws.claim(draw.slug, carla.id)
      _ = render(view)

      refute has_element?(view, "#quick-confirm-yes")
      assert has_element?(view, "#quick-pick-#{carla.id}[disabled]")
      refute has_element?(view, "#quick-reveal")
    end

    test "la hoja se cierra con Escape", %{conn: conn, draw: draw} do
      {:ok, view, _html} = live(conn, ~p"/s/#{draw.slug}")
      view |> element("#quick-start") |> render_click()
      view |> element("#quick-sheet") |> render_keydown(%{"key" => "Escape"})
      refute has_element?(view, "#quick-sheet")
    end

    test "sorteo inexistente", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/s/no-existe")
      assert has_element?(view, "#quick-draw-missing")
    end
  end

  describe "organizador" do
    setup do
      create_draw!()
    end

    test "comparte, libera nombres y borra", %{
      conn: conn,
      draw: draw,
      admin_key: key,
      public: public
    } do
      dani = participant(public, "Dani")
      {:ok, %{secret: secret}} = QuickDraws.claim(draw.slug, dani.id)

      {:ok, view, _html} = live(conn, ~p"/s/#{draw.slug}")
      render_hook(view, "keys", %{"me" => nil, "org" => key})

      assert has_element?(view, "#quick-admin")
      assert has_element?(view, "#quick-share-primary[data-share-primary]")
      assert has_element?(view, "#quick-share[data-url$='/s/#{draw.slug}']")
      refute has_element?(view, "#quick-manage")

      view |> element("#quick-manage-toggle") |> render_click()
      assert has_element?(view, "#quick-org-link-url[value$='#org=#{key}']")

      view |> element("#quick-release-#{dani.id}") |> render_click()
      assert {:error, :invalid} = QuickDraws.restore(draw.slug, secret)
      refute has_element?(view, "#quick-release-#{dani.id}")

      view |> element("#quick-delete") |> render_click()
      assert_redirect(view, ~p"/sorteo-rapido")
      assert QuickDraws.get_public(draw.slug) == nil
    end

    test "si lo borran con la página abierta, lo que llega tarde no la rompe", %{
      conn: conn,
      draw: draw,
      admin_key: key
    } do
      {:ok, view, _html} = live(conn, ~p"/s/#{draw.slug}")
      :ok = QuickDraws.delete_draw(draw.slug, key)
      assert render(view) =~ "quick-draw-missing"

      send(view.pid, {:quick_draw, :changed})
      render_hook(view, "keys", %{"me" => "x", "org" => key})
      assert has_element?(view, "#quick-draw-missing")
    end

    test "quien mira se entera si liberan su nombre", %{
      conn: conn,
      draw: draw,
      admin_key: key,
      public: public
    } do
      ana = participant(public, "Ana")
      {:ok, %{secret: secret}} = QuickDraws.claim(draw.slug, ana.id)

      {:ok, view, _html} = live(conn, ~p"/s/#{draw.slug}")
      render_hook(view, "keys", %{"me" => secret})
      assert has_element?(view, "#quick-reveal")

      :ok = QuickDraws.release(draw.slug, key, ana.id)
      _ = render(view)

      refute has_element?(view, "#quick-reveal")
      assert_push_event(view, "quick:forget", %{kind: "me"})
    end
  end

  describe "vista previa al compartir" do
    setup do
      create_draw!(%{"exchange_date" => "2026-12-24"})
    end

    @png <<137, 80, 78, 71, 13, 10, 26, 10, 13::32, "IHDR", 1200::32, 630::32, 8, 6, 0, 0, 0,
           0::32>>

    test "título, descripción con los datos y la imagen que sube quien organiza", %{
      conn: conn,
      draw: draw,
      admin_key: key
    } do
      html = conn |> get(~p"/s/#{draw.slug}") |> html_response(200)
      doc = LazyHTML.from_document(html)

      meta =
        &(doc |> LazyHTML.query("meta[property='og:#{&1}']") |> LazyHTML.attribute("content"))

      assert ["Amigo invisible «Cena de Navidad»"] = meta.("title")
      assert [description] = meta.("description")
      assert description =~ "24 dic 2026 · 20 EUR · 4 personas"
      assert [image] = meta.("image")
      refute image =~ "/s/#{draw.slug}/image.png"
      assert html =~ ~s(content="noindex, nofollow")

      # El navegador del organizador dibuja y sube la imagen.
      {:ok, view, _html} = live(build_conn(), ~p"/s/#{draw.slug}")
      render_hook(view, "keys", %{"org" => key})
      assert has_element?(view, "#quick-share-image[phx-hook='InviteImage']")

      card_key =
        view
        |> element("#quick-share-image")
        |> render()
        |> LazyHTML.from_fragment()
        |> LazyHTML.attribute("data-key")
        |> hd()

      assert render_hook(view, "invite-link:image", %{
               "png" => Base.encode64(@png),
               "key" => card_key
             })

      assert has_element?(view, "#quick-share-image[data-stored-key='#{card_key}']")

      html = build_conn() |> get(~p"/s/#{draw.slug}") |> html_response(200)
      assert html =~ "/s/#{draw.slug}/image.png?v=#{card_key}"

      conn = get(build_conn(), ~p"/s/#{draw.slug}/image.png")
      assert response(conn, 200) == @png
      assert response_content_type(conn, :png)
    end

    test "sin clave de organizador no se puede subir", %{conn: conn, draw: draw} do
      {:ok, view, _html} = live(conn, ~p"/s/#{draw.slug}")
      refute has_element?(view, "#quick-share-image")
      render_hook(view, "invite-link:image", %{"png" => Base.encode64(@png), "key" => "x"})
      assert QuickDraws.share_image(draw.slug) == :error
      assert conn |> get(~p"/s/#{draw.slug}/image.png") |> response(404)
    end

    test "rechaza lo que no es un PNG de 1200×630", %{draw: draw, admin_key: key} do
      assert {:error, :invalid_image} = QuickDraws.put_share_image(draw.slug, key, "nope", "k")
      assert {:error, :unauthorized} = QuickDraws.put_share_image(draw.slug, "mala", @png, "k")
      assert :ok = QuickDraws.put_share_image(draw.slug, key, @png, "k")
    end
  end

  test "la landing enlaza al sorteo rápido", %{conn: conn} do
    html = conn |> get(~p"/") |> html_response(200)
    assert html =~ ~s(id="landing-quick-cta")
    assert html =~ ~s(href="/sorteo-rapido")
  end
end
