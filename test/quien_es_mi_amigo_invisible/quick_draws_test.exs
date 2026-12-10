defmodule QuienEsMiAmigoInvisible.QuickDrawsTest do
  use QuienEsMiAmigoInvisible.DataCase, async: true

  alias QuienEsMiAmigoInvisible.QuickDraws
  alias QuienEsMiAmigoInvisible.QuickDraws.{Participant, QuickDraw}

  # Casillas del formulario: una puede traer varios nombres pegados.
  @names ["Ana", "Bruno, Carla; Dani", "", "  Eva  "]

  defp create!(attrs \\ %{}, opts \\ []) do
    {:ok, result} =
      QuickDraws.create_draw(
        Map.merge(%{"name" => "Amigos Navidad", "participants" => @names}, attrs),
        opts
      )

    result
  end

  defp create(participants, exclusions \\ []) do
    QuickDraws.create_draw(%{
      "name" => "Grupo",
      "participants" => participants,
      "exclusions" => exclusions
    })
  end

  defp receivers(draw) do
    participants =
      Repo.all(from p in Participant, where: p.quick_draw_id == ^draw.id, preload: :receiver)

    Map.new(participants, &{&1.name, &1.receiver.name})
  end

  describe "create_draw/2" do
    test "sortea al crear: todos regalan a otro y todos reciben una vez" do
      %{draw: draw, admin_key: key} = create!(%{}, locale: "en")

      assert is_binary(key) and byte_size(key) >= 32
      assert draw.locale == "en"
      assert String.length(draw.slug) >= 12

      participants = Repo.all(from p in Participant, where: p.quick_draw_id == ^draw.id)

      assert Enum.map(Enum.sort_by(participants, & &1.position), & &1.name) ==
               ~w(Ana Bruno Carla Dani Eva)

      receivers = Enum.map(participants, & &1.receiver_id)
      assert Enum.sort(receivers) == Enum.sort(Enum.map(participants, & &1.id))
      assert Enum.all?(participants, &(&1.receiver_id != &1.id))
      assert Enum.all?(participants, &is_nil(&1.claimed_at))
    end

    test "no guarda la clave del organizador en claro" do
      %{draw: draw, admin_key: key} = create!()
      stored = Repo.get!(QuickDraw, draw.id)
      refute stored.admin_key_hash == key
      assert QuickDraws.admin?(draw.slug, key)
      refute QuickDraws.admin?(draw.slug, key <> "x")
      refute QuickDraws.admin?(draw.slug, nil)
    end

    test "valida participantes: mínimo, repetidos y largos" do
      assert {:error, cs} = create(["A", "B", ""])
      assert %{participants: ["hacen falta al menos 3 personas"]} = errors_on(cs)

      assert {:error, cs} = create(["Ana", "Bruno", "ána"])
      assert [msg] = errors_on(cs).participants
      assert msg =~ "ána"

      assert {:error, cs} = create(["A", "B", String.duplicate("x", 41)])
      assert [msg] = errors_on(cs).participants
      assert msg =~ "demasiado largo"

      assert {:error, cs} = create([Enum.map_join(1..51, ",", &"P#{&1}")])
      assert %{participants: ["como máximo 50 personas"]} = errors_on(cs)
    end

    test "acepta las casillas como mapa indexado (formulario)" do
      assert {:ok, %{draw: draw}} = create(%{"1" => "Bruno", "0" => "Ana", "2" => "Carla"})
      names = draw.slug |> QuickDraws.get_public() |> Map.fetch!(:participants)
      assert Enum.map(names, & &1.name) == ~w(Ana Bruno Carla)
    end

    test "presupuesto y fecha opcionales; caducidad según la fecha" do
      today = ~D[2026-12-01]

      %{draw: draw} =
        create!(
          %{"budget_amount" => "20", "budget_currency" => "EUR", "exchange_date" => "2026-12-24"},
          today: today
        )

      assert Decimal.equal?(draw.budget_amount, 20)
      assert draw.expires_on == ~D[2027-02-22]

      %{draw: no_date} = create!(%{}, today: today)
      assert no_date.expires_on == Date.add(today, 180)

      # Una fecha absurda no deja el sorteo para siempre.
      %{draw: far} = create!(%{"exchange_date" => "9999-12-31"}, today: today)
      assert far.expires_on == Date.add(today, 2 * 365 + 60)
    end

    test "presupuesto en céntimos como mucho" do
      %{draw: draw} = create!(%{"budget_amount" => "12.345"})
      assert Decimal.equal?(draw.budget_amount, Decimal.new("12.35"))

      for tiny <- ["1e-400", "0.001"] do
        assert {:error, changeset} =
                 QuickDraws.create_draw(%{
                   "name" => "Grupo",
                   "participants" => @names,
                   "budget_amount" => tiny
                 })

        assert changeset.errors[:budget_amount]
      end

      assert {:error, _} =
               QuickDraws.create_draw(%{
                 "name" => "Grupo",
                 "participants" => @names,
                 "budget_amount" => "1e999999"
               })
    end
  end

  describe "bloqueos" do
    test "se respetan siempre (con tres, solo queda un reparto posible)" do
      for _ <- 1..10 do
        {:ok, %{draw: draw}} =
          create(~w(Ana Bruno Carla), [
            %{"giver" => "ana", "receiver" => "Bruno", "both" => "false"}
          ])

        assert receivers(draw) == %{"Ana" => "Carla", "Carla" => "Bruno", "Bruno" => "Ana"}
      end
    end

    test "en los dos sentidos, para parejas" do
      rules = [
        %{"giver" => "Ana", "receiver" => "Bruno", "both" => "true"},
        %{"giver" => "Carla", "receiver" => "Dani", "both" => "true"}
      ]

      for _ <- 1..10 do
        {:ok, %{draw: draw}} = create(~w(Ana Bruno Carla Dani Eva), rules)
        r = receivers(draw)

        for {a, b} <- [{"Ana", "Bruno"}, {"Carla", "Dani"}] do
          refute r[a] == b
          refute r[b] == a
        end
      end
    end

    test "las filas vacías se ignoran" do
      assert {:ok, _} = create(~w(Ana Bruno Carla), [%{"giver" => "", "receiver" => ""}])
    end

    test "errores: incompletos, misma persona, nombre que ya no está e imposible" do
      assert {:error, cs} = create(~w(Ana Bruno Carla), [%{"giver" => "Ana", "receiver" => ""}])
      assert %{exclusions: ["elige las dos personas de cada bloqueo"]} = errors_on(cs)

      assert {:error, cs} =
               create(~w(Ana Bruno Carla), [%{"giver" => "Ana", "receiver" => "ana"}])

      assert %{exclusions: ["un bloqueo necesita dos personas distintas"]} = errors_on(cs)

      assert {:error, cs} =
               create(~w(Ana Bruno Carla), [%{"giver" => "Ana", "receiver" => "Zoe"}])

      assert %{exclusions: ["«Zoe» ya no está en la lista"]} = errors_on(cs)

      # Ana y Bruno solo podrían regalar a Carla.
      assert {:error, cs} =
               create(~w(Ana Bruno Carla), [
                 %{"giver" => "Ana", "receiver" => "Bruno", "both" => "true"}
               ])

      assert %{exclusions: ["con estos bloqueos no hay forma de sortear: quita alguno"]} =
               errors_on(cs)
    end
  end

  describe "límite por conexión" do
    test "como mucho 10 por hora desde la misma huella; otras conexiones siguen" do
      key = :crypto.strong_rand_bytes(32)

      for _ <- 1..10, do: create!(%{}, client_key: key)

      assert {:error, :rate_limited} =
               QuickDraws.create_draw(%{"name" => "Otro", "participants" => @names},
                 client_key: key
               )

      assert {:ok, _} =
               QuickDraws.create_draw(%{"name" => "Otro", "participants" => @names},
                 client_key: :crypto.strong_rand_bytes(32)
               )

      # Pasada la hora, vuelve a dejar (hasta 30 al día).
      Repo.update_all(from(d in QuickDraw, where: d.creator_key == ^key),
        set: [inserted_at: DateTime.add(DateTime.utc_now(:second), -2, :hour)]
      )

      assert {:ok, _} =
               QuickDraws.create_draw(%{"name" => "Otro", "participants" => @names},
                 client_key: key
               )
    end

    test "30 al día" do
      key = :crypto.strong_rand_bytes(32)
      ids = for _ <- 1..30, do: create!().draw.id

      # Repartidos en las últimas horas: ninguno cuenta para el límite por hora.
      Repo.update_all(from(d in QuickDraw, where: d.id in ^ids),
        set: [creator_key: key, inserted_at: DateTime.add(DateTime.utc_now(:second), -3, :hour)]
      )

      assert {:error, :rate_limited} =
               QuickDraws.create_draw(%{"name" => "Otro", "participants" => @names},
                 client_key: key
               )
    end

    test "los datos no válidos no cuentan ni se comprueban antes que el límite" do
      key = :crypto.strong_rand_bytes(32)
      for _ <- 1..10, do: create!(%{}, client_key: key)

      assert {:error, %Ecto.Changeset{}} =
               QuickDraws.create_draw(%{"name" => "Otro", "participants" => ["A"]},
                 client_key: key
               )
    end
  end

  describe "summaries/1" do
    test "resume los sorteos que existen e ignora los demás" do
      %{draw: draw} = create!(%{"exchange_date" => "2026-12-24"})
      [first | _] = QuickDraws.get_public(draw.slug).participants
      {:ok, _} = QuickDraws.claim(draw.slug, first.id)

      slug = draw.slug
      assert %{^slug => summary} = found = QuickDraws.summaries([slug, "no-existe", slug, nil, 7])
      assert map_size(found) == 1

      assert summary == %{
               name: "Amigos Navidad",
               exchange_date: ~D[2026-12-24],
               people: 5,
               claimed: 1
             }
    end

    test "sin lista válida no hay nada" do
      assert QuickDraws.summaries([]) == %{}
      assert QuickDraws.summaries("slug") == %{}
    end
  end

  describe "claim/2 y restore/2" do
    setup do
      %{draw: draw, admin_key: key} = create!()
      %{draw: draw, admin_key: key, public: QuickDraws.get_public(draw.slug)}
    end

    test "la vista pública no incluye a quién regala nadie", %{public: public} do
      assert length(public.participants) == 5

      assert Enum.all?(
               public.participants,
               &(Map.keys(&1) |> Enum.sort() == [:claimed?, :id, :name])
             )

      refute Map.has_key?(public, :admin_key_hash)
    end

    test "un nombre solo se descubre una vez y la clave lo recupera", %{
      draw: draw,
      public: public
    } do
      [ana | _] = public.participants
      QuickDraws.subscribe(draw.id)

      assert {:ok, %{secret: secret, me: %{name: "Ana"}, receiver: receiver}} =
               QuickDraws.claim(draw.slug, ana.id)

      assert receiver != "Ana"
      assert_receive {:quick_draw, :changed}

      assert {:error, :already_claimed} = QuickDraws.claim(draw.slug, ana.id)

      assert {:ok, %{me: %{name: "Ana"}, receiver: ^receiver}} =
               QuickDraws.restore(draw.slug, secret)

      assert {:error, :invalid} = QuickDraws.restore(draw.slug, "otra")
      assert {:error, :invalid} = QuickDraws.restore("otro-sorteo", secret)

      assert Enum.find(QuickDraws.get_public(draw.slug).participants, &(&1.id == ana.id)).claimed?
    end

    test "lista de deseos: la escribe quien descubrió el nombre y la lee quien le regala", %{
      draw: draw,
      admin_key: key,
      public: public
    } do
      [ana | _] = public.participants
      {:ok, %{secret: ana_secret, receiver: ana_gives_to}} = QuickDraws.claim(draw.slug, ana.id)

      # Quien regala a Ana.
      giver = Repo.one!(from p in Participant, where: p.receiver_id == ^ana.id)
      {:ok, %{secret: giver_secret}} = QuickDraws.claim(draw.slug, giver.id)
      assert {:ok, %{receiver_wishlist: nil}} = QuickDraws.restore(draw.slug, giver_secret)

      assert {:ok, "Talla M\nNada de calcetines"} =
               QuickDraws.update_wishlist(draw.slug, ana_secret, %{
                 "wishlist" => "  Talla M\nNada de calcetines  "
               })

      assert {:ok, %{me: %{wishlist: "Talla M\nNada de calcetines"}}} =
               QuickDraws.restore(draw.slug, ana_secret)

      assert {:ok, %{receiver: "Ana", receiver_wishlist: "Talla M\nNada de calcetines"}} =
               QuickDraws.restore(draw.slug, giver_secret)

      # Nadie más la ve: ni Ana ve la de a quien regala como suya, ni está
      # en la vista pública, y en la base de datos va cifrada.
      assert {:ok, %{receiver: ^ana_gives_to}} = QuickDraws.restore(draw.slug, ana_secret)
      refute inspect(QuickDraws.get_public(draw.slug)) =~ "calcetines"

      raw =
        Repo.one!(
          from p in "quick_draw_participants",
            where: p.id == type(^ana.id, :binary_id),
            select: p.wishlist
        )

      refute raw =~ "calcetines"

      # Vacía, se borra; demasiado larga o con otra clave, no.
      assert {:ok, nil} = QuickDraws.update_wishlist(draw.slug, ana_secret, %{"wishlist" => " "})

      assert {:error, %Ecto.Changeset{}} =
               QuickDraws.update_wishlist(draw.slug, ana_secret, %{
                 "wishlist" => String.duplicate("x", 1001)
               })

      assert {:error, :invalid} =
               QuickDraws.update_wishlist(draw.slug, "otra", %{"wishlist" => "x"})

      # Al liberar el nombre, la lista se va con él.
      {:ok, _} = QuickDraws.update_wishlist(draw.slug, ana_secret, %{"wishlist" => "Libros"})
      :ok = QuickDraws.release(draw.slug, key, ana.id)
      {:ok, %{secret: new_secret}} = QuickDraws.claim(draw.slug, ana.id)
      assert {:ok, %{me: %{wishlist: nil}}} = QuickDraws.restore(draw.slug, new_secret)
    end

    test "ids de otro sorteo o inválidos no valen", %{draw: draw} do
      %{draw: other} = create!()
      [p | _] = QuickDraws.get_public(other.slug).participants

      assert {:error, :not_found} = QuickDraws.claim(draw.slug, p.id)
      assert {:error, :not_found} = QuickDraws.claim(draw.slug, "no-es-uuid")
      assert {:error, :not_found} = QuickDraws.claim("nope", p.id)
    end

    test "el organizador libera un nombre y la clave anterior deja de valer", %{
      draw: draw,
      admin_key: key,
      public: public
    } do
      [ana | _] = public.participants
      {:ok, %{secret: secret}} = QuickDraws.claim(draw.slug, ana.id)

      assert {:error, :unauthorized} = QuickDraws.release(draw.slug, "mala", ana.id)
      assert :ok = QuickDraws.release(draw.slug, key, ana.id)
      assert {:error, :invalid} = QuickDraws.restore(draw.slug, secret)
      assert {:ok, _} = QuickDraws.claim(draw.slug, ana.id)
    end

    test "el organizador borra el sorteo", %{draw: draw, admin_key: key} do
      assert {:error, :unauthorized} = QuickDraws.delete_draw(draw.slug, "mala")
      assert :ok = QuickDraws.delete_draw(draw.slug, key)
      assert QuickDraws.get_public(draw.slug) == nil

      assert Repo.aggregate(from(p in Participant, where: p.quick_draw_id == ^draw.id), :count) ==
               0
    end
  end

  test "purge_expired/1 borra solo los caducados" do
    %{draw: old} = create!(%{}, today: ~D[2025-01-01])
    %{draw: fresh} = create!()

    assert QuickDraws.purge_expired(Date.utc_today()) >= 1
    assert QuickDraws.get_public(old.slug) == nil
    assert QuickDraws.get_public(fresh.slug)
  end
end
