# Tests del algoritmo puro `QuienEsMiAmigoInvisible.Groups.Draw` (sin DB,
# sin app arrancada, sin LiveView).
#
# Con PostgreSQL disponible (usa el alias `test` estándar):
#
#     mix test test/quien_es_mi_amigo_invisible/groups/draw_test.exs
#
# Sin DB (el alias `test` ejecuta `ecto.create`; se salta el alias así):
#
#     MIX_ENV=test mix run --no-start -e \
#       'ExUnit.start(); Code.require_file("test/quien_es_mi_amigo_invisible/groups/draw_test.exs")'
#
# Los tests de aleatoriedad fijan la semilla de `:rand` del proceso, por lo
# que son deterministas y no flaky: verifican propiedades (cobertura de
# todos los matchings permitidos) con un resultado reproducible.

defmodule QuienEsMiAmigoInvisible.Groups.DrawTest do
  use ExUnit.Case, async: true

  alias QuienEsMiAmigoInvisible.Groups.Draw

  @seed {2026, 9, 5}

  @base_color_names ~w(Rojo Azul Verde Amarillo Naranja Morado Rosa Turquesa Marrón Fucsia Gris Blanco)
  @base_color_names_en ~w(Red Blue Green Yellow Orange Purple Pink Turquoise Brown Magenta Gray White)

  defp seed! do
    :rand.seed(:exsss, @seed)
  end

  defp normalize(assignments) do
    assignments |> Enum.sort() |> List.to_tuple()
  end

  defp valid_derangement?(members, exclusions, assignments) do
    sorted_members = Enum.sort(members)

    map_size(assignments) == length(members) and
      Enum.sort(Map.keys(assignments)) == sorted_members and
      Enum.sort(Map.values(assignments)) == sorted_members and
      Enum.all?(assignments, fn {giver, receiver} ->
        giver != receiver and {giver, receiver} not in exclusions
      end)
  end

  defp draw_many(members, exclusions, times) do
    Enum.map(1..times//1, fn _i ->
      {:ok, assignments} = Draw.draw(members, exclusions)
      assignments
    end)
  end

  describe "draw/2" do
    @tag timeout: 2_000
    test "rechaza un cuello de botella de Hall con 50 miembros sin busqueda exponencial" do
      :rand.seed(:exsss, {4, 5, 6})
      members = Enum.to_list(1..50)

      exclusions =
        for giver <- 1..26, receiver <- 26..50, giver != receiver, do: {giver, receiver}

      assert {:error, :impossible} = Draw.draw(members, exclusions)
    end

    test "devuelve un derangement válido (bijection, sin auto-regalo, sin exclusiones rotas)" do
      seed!()

      members = [:ana, :bruno, :carla, :dani]
      exclusions = [{:ana, :bruno}, {:carla, :dani}, {:dani, :ana}]

      assert {:ok, assignments} = Draw.draw(members, exclusions)
      assert valid_derangement?(members, exclusions, assignments)
    end

    test "con 2 miembros devuelve el único derangement posible" do
      assert {:ok, assignments} = Draw.draw([:a, :b], [])
      assert assignments == %{a: :b, b: :a}
    end

    test "con 1 miembro es imposible (auto-regalo vedado por definición)" do
      assert {:error, :impossible} = Draw.draw([:a], [])
    end

    test "las exclusiones son direccionales: {a, b} no bloquea b → a" do
      seed!()

      # Con 3 miembros y solo {:a, :b} vetado, el único derangement válido
      # exige b → a (prueba que el reverso no quedó bloqueado).
      assert {:ok, assignments} = Draw.draw([:a, :b, :c], [{:a, :b}])
      assert assignments == %{a: :c, b: :a, c: :b}
    end

    test "vetos recíprocos de pareja siguen siendo sorteables con 4" do
      seed!()

      members = [:ana, :bruno, :carla, :dani]
      exclusions = [{:ana, :bruno}, {:bruno, :ana}]

      assert {:ok, assignments} = Draw.draw(members, exclusions)
      assert valid_derangement?(members, exclusions, assignments)
    end

    test "todos los resultados son derangements válidos en tandas repetidas" do
      seed!()

      members = Enum.map(1..8, &:"m#{&1}")
      exclusions = [{:m1, :m2}, {:m2, :m1}, {:m3, :m4}]

      for assignments <- draw_many(members, exclusions, 50) do
        assert valid_derangement?(members, exclusions, assignments)
      end
    end
  end

  describe "draw/2 imposibilidad" do
    test "un giver vetado para todos es imposible" do
      members = [:a, :b, :c]

      assert {:error, :impossible} = Draw.draw(members, [{:a, :b}, {:a, :c}])
      refute Draw.feasible?(members, [{:a, :b}, {:a, :c}])
    end

    test "un receiver vetado desde todos es imposible" do
      members = [:a, :b, :c]

      assert {:error, :impossible} = Draw.draw(members, [{:a, :b}, {:c, :b}])
      refute Draw.feasible?(members, [{:a, :b}, {:c, :b}])
    end

    test "violación de Hall sin ningún vértice muerto es imposible" do
      # :a y :b solo pueden regalar a :c; :c y :d solo se regalan entre sí
      # cuando :a/::b quedan descolgados.
      members = [:a, :b, :c, :d]
      exclusions = [{:a, :b}, {:a, :d}, {:b, :a}, {:b, :d}]

      assert {:error, :impossible} = Draw.draw(members, exclusions)
      refute Draw.feasible?(members, exclusions)
    end

    test "casos factibles devuelven true" do
      assert Draw.feasible?([:a, :b, :c], [])
      assert Draw.feasible?([:a, :b, :c, :d], [{:a, :b}])
      assert Draw.feasible?([:a, :b, :c, :d], [{:a, :b}, {:b, :a}])
      assert Draw.feasible?([:a, :b], [])
    end
  end

  describe "draw/2 aleatoriedad sin sesgo por orden fijo" do
    test "con 4 miembros sin exclusiones los 9 derangements son alcanzables" do
      seed!()

      members = [:a, :b, :c, :d]

      reached =
        members
        |> draw_many([], 1000)
        |> MapSet.new(&normalize/1)

      # !4 = 9 matchings perfectos permitidos: todos aparecen
      assert MapSet.size(reached) == 9
    end

    test "con 3 miembros ambos derangements aparecen" do
      seed!()

      reached =
        [:a, :b, :c]
        |> draw_many([], 200)
        |> MapSet.new(&normalize/1)

      assert MapSet.size(reached) == 2
    end

    test "el orden de la lista de entrada no fija el resultado" do
      seed!()
      {:ok, straight} = Draw.draw([:a, :b, :c, :d, :e], [])
      first = normalize(straight)

      seed!()
      {:ok, reversed} = Draw.draw(Enum.reverse([:a, :b, :c, :d, :e]), [])
      second = normalize(reversed)

      # Con la misma semilla, barajar el orden de entrada produce otro
      # sorteo: el algoritmo no encadena el resultado al orden de llegada.
      assert first != second
      assert valid_derangement?([:a, :b, :c, :d, :e], [], straight)
      assert valid_derangement?([:a, :b, :c, :d, :e], [], reversed)
    end
  end

  describe "draw/2 con 50 participantes" do
    test "sortea válido con un veto por miembro" do
      seed!()

      members = Enum.to_list(1..50)
      exclusions = Enum.map(1..49, &{&1, &1 + 1}) ++ [{50, 1}]

      assert Draw.feasible?(members, exclusions)
      assert {:ok, assignments} = Draw.draw(members, exclusions)
      assert valid_derangement?(members, exclusions, assignments)
    end

    test "sortea válido con dos vetos por miembro y repetido" do
      seed!()

      members = Enum.to_list(1..50)

      exclusions =
        Enum.flat_map(1..50, fn i ->
          [{i, rem(i, 50) + 1}, {i, rem(i + 1, 50) + 1}, {i, rem(i, 50) + 1}]
        end)

      assert Draw.feasible?(members, exclusions)
      assert {:ok, assignments} = Draw.draw(members, exclusions)
      assert valid_derangement?(members, exclusions, assignments)
    end
  end

  describe "draw/2 y feasible?/2 entrada malformada" do
    test "miembros: no lista, vacía o duplicados" do
      # apply/3: dispatch dinámico para pasar argumentos deliberadamente
      # malformados sin chocar con los @spec en tiempo de compilación.
      assert_raise ArgumentError, ~r/lista_de_miembros/, fn ->
        apply(Draw, :draw, [:no_soy_lista, []])
      end

      assert_raise ArgumentError, ~r/lista de miembros/, fn -> Draw.draw([], []) end
      assert_raise ArgumentError, ~r/duplicados/, fn -> Draw.draw([:a, :b, :a], []) end

      assert_raise ArgumentError, ~r/lista_de_miembros/, fn ->
        apply(Draw, :feasible?, [:no_soy_lista, []])
      end

      assert_raise ArgumentError, ~r/duplicados/, fn -> Draw.feasible?([:a, :a], []) end
    end

    test "exclusiones: no lista, tupla malformada, desconocida o auto-exclusión" do
      assert_raise ArgumentError, ~r/se esperaba/, fn ->
        apply(Draw, :draw, [[:a, :b], {:a, :b}])
      end

      assert_raise ArgumentError, ~r/malformada/, fn -> Draw.draw([:a, :b], [:ab]) end
      assert_raise ArgumentError, ~r/malformada/, fn -> Draw.draw([:a, :b], [42]) end
      assert_raise ArgumentError, ~r/malformada/, fn -> Draw.draw([:a, :b], [{:a, :b, :c}]) end

      assert_raise ArgumentError, ~r/desconocido/, fn -> Draw.draw([:a, :b], [{:a, :zz}]) end
      assert_raise ArgumentError, ~r/desconocido/, fn -> Draw.draw([:a, :b], [{:zz, :b}]) end

      assert_raise ArgumentError, ~r/auto-exclusión/, fn ->
        Draw.draw([:a, :b], [{:a, :a}])
      end

      assert_raise ArgumentError, ~r/auto-exclusión/, fn ->
        Draw.feasible?([:a, :b], [{:a, :a}])
      end
    end
  end

  describe "repair/2" do
    test "3 → 2: P pasa a regalar a Q y queda un ciclo de dos" do
      assignments = %{a: :b, b: :c, c: :a}

      assert Draw.repair(assignments, :b) ==
               {:ok, %{a: :c, c: :a}, %{giver_id: :a, receiver_id: :c}}
    end

    test "4 miembros: solo cambia el eslabón P → Q, el resto intacto" do
      assignments = %{a: :b, b: :c, c: :d, d: :a}

      assert {:ok, repaired, meta} = Draw.repair(assignments, :c)
      assert meta == %{giver_id: :b, receiver_id: :d}
      assert repaired == %{a: :b, b: :d, d: :a}
      assert valid_derangement?([:a, :b, :d], [], repaired)
    end

    test "ciclo recíproco de dos miembros se rechaza (produciría auto-regalo)" do
      assignments = %{a: :b, b: :a}

      assert {:error, :reciprocal_cycle} = Draw.repair(assignments, :a)
      assert {:error, :reciprocal_cycle} = Draw.repair(assignments, :b)
    end

    test "ciclo recíproco embebido en un sorteo mayor se rechaza sin cambios" do
      assignments = %{a: :b, b: :a, c: :d, d: :c}

      assert {:error, :reciprocal_cycle} = Draw.repair(assignments, :b)
      assert {:error, :reciprocal_cycle} = Draw.repair(assignments, :a)
    end

    test "leaver que no participa en el sorteo" do
      assignments = %{a: :b, b: :c, c: :a}
      assert {:error, :leaver_not_found} = Draw.repair(assignments, :zz)
    end

    test "integración: sortear y reparar el resultado queda consistente" do
      seed!()

      members = [:a, :b, :c, :d, :e, :f]
      {:ok, assignments} = Draw.draw(members, [])
      leaver = :c

      assert {:ok, repaired, %{giver_id: giver, receiver_id: receiver}} =
               Draw.repair(assignments, leaver)

      assert giver != leaver and receiver != leaver
      assert repaired[giver] == receiver
      assert Map.delete(assignments, leaver) |> Map.put(giver, receiver) == repaired
      assert valid_derangement?(List.delete(members, leaver), [], repaired)
    end
  end

  describe "repair/2 entrada malformada" do
    test "no es un mapa" do
      assert_raise ArgumentError, ~r/mapa de asignaciones/, fn ->
        Draw.repair([a: :b], :a)
      end
    end

    test "menos de 2 pares, auto-regalo o permutación rota" do
      assert_raise ArgumentError, ~r/al menos 2/, fn -> Draw.repair(%{}, :a) end
      assert_raise ArgumentError, ~r/al menos 2/, fn -> Draw.repair(%{a: :b}, :a) end

      assert_raise ArgumentError, ~r/auto-regalo/, fn ->
        Draw.repair(%{a: :a, b: :c, c: :b}, :a)
      end

      assert_raise ArgumentError, ~r/permutación/, fn ->
        Draw.repair(%{a: :b, b: :c, c: :b}, :a)
      end

      assert_raise ArgumentError, ~r/permutación/, fn ->
        Draw.repair(%{a: :b, b: :a, c: :d}, :a)
      end
    end
  end

  describe "colors/1" do
    test "asigna colores únicos y legibles" do
      seed!()

      members = [:ana, :bruno, :carla, :dani, :eva]
      colors = Draw.colors(members)

      assert map_size(colors) == length(members)
      assert MapSet.new(Map.keys(colors)) == MapSet.new(members)

      values = Map.values(colors)
      assert length(Enum.uniq(values)) == length(values)

      for color <- values do
        assert String.starts_with?(color <> " ", base_prefixes())
      end
    end

    test "con más de 12 miembros compone variantes únicas" do
      seed!()

      members = Enum.to_list(1..13)
      colors = Draw.colors(members)

      assert map_size(colors) == 13
      values = Map.values(colors)
      assert length(Enum.uniq(values)) == 13

      # 12 bases + al menos 1 variación compuesta ("Rojo brillante ✨")
      combos = Enum.count(values, &(String.split(&1) |> length() > 2))
      assert combos >= 1

      for color <- values do
        assert String.starts_with?(color <> " ", base_prefixes())
      end
    end

    test "soporta hasta 50 miembros con colores únicos" do
      seed!()

      members = Enum.to_list(1..50)
      colors = Draw.colors(members)

      assert map_size(colors) == 50
      values = Map.values(colors)
      assert length(Enum.uniq(values)) == 50
    end

    test "más de 50 miembros se rechaza" do
      seed!()

      assert_raise ArgumentError, ~r/hasta 50/, fn ->
        Draw.colors(Enum.to_list(1..51))
      end
    end

    test "la asignación no es predecible por el orden de la lista" do
      seed!()
      members = [:ana, :bruno, :carla, :dani, :eva]

      straight = Draw.colors(members)

      seed!()
      reversed = Draw.colors(Enum.reverse(members))

      # Mismo conjunto y misma semilla: al invertir el orden de entrada la
      # correspondencia persona ↔ color cambia (no alfabética ni posicional).
      assert straight != reversed
      assert MapSet.new(Map.values(straight)) == MapSet.new(Map.values(reversed))
    end

    test "en inglés, bases y variantes con el orden natural del idioma" do
      seed!()

      colors = Draw.colors(Enum.to_list(1..50), "en")
      values = Map.values(colors)
      assert length(Enum.uniq(values)) == 50

      {bases, combos} = Enum.split_with(values, &(length(String.split(&1)) == 2))
      assert length(bases) == 12

      for color <- bases do
        assert String.starts_with?(color <> " ", base_prefixes(@base_color_names_en))
      end

      # "Dark purple 🌙": modificador delante y el color en minúscula.
      for color <- combos do
        assert color =~ ~r/^(Bright|Dark|Light|Neon|Pastel) [a-z]+ \S+$/u
      end

      refute Enum.any?(values, &String.contains?(&1, ["Morado", "oscuro", "neón"]))
    end

    test "misma semilla: mismo reparto en español y en inglés" do
      members = [:ana, :bruno, :carla, :dani, :eva]

      seed!()
      es = Draw.colors(members, "es")
      seed!()
      en = Draw.colors(members, "en")

      emoji = fn label -> label |> String.split() |> List.last() end

      assert Map.new(es, fn {m, c} -> {m, emoji.(c)} end) ==
               Map.new(en, fn {m, c} -> {m, emoji.(c)} end)
    end

    test "un idioma desconocido o nil cae en español" do
      for locale <- [nil, "fr"] do
        seed!()

        for color <- Map.values(Draw.colors([:a, :b, :c], locale)) do
          assert String.starts_with?(color <> " ", base_prefixes())
        end
      end
    end

    test "entrada malformada" do
      assert_raise ArgumentError, ~r/lista de miembros/, fn -> Draw.colors(:no_lista) end
      assert_raise ArgumentError, ~r/lista de miembros/, fn -> Draw.colors([]) end
      assert_raise ArgumentError, ~r/duplicados/, fn -> Draw.colors([:a, :a]) end
    end
  end

  describe "color_hex/1" do
    test "resuelve todas las etiquetas de colors/2 en los dos idiomas" do
      for locale <- ["es", "en"] do
        labels = Draw.colors(Enum.to_list(1..50), locale) |> Map.values()

        for label <- labels do
          assert Draw.color_hex(label) =~ ~r/^#[0-9A-F]{6}$/, label
        end
      end
    end

    test "las variantes ajustan el tono base" do
      assert Draw.color_hex("Fucsia 🌺") == "#E0288F"
      assert Draw.color_hex("Morado oscuro 🌙") == Draw.color_hex("Dark purple 🌙")
      refute Draw.light_color?(Draw.color_hex("Morado oscuro 🌙"))
      assert Draw.light_color?(Draw.color_hex("Blanco ☁️"))
      refute Draw.light_color?(Draw.color_hex("Fucsia 🌺"))
      refute Draw.light_color?(Draw.color_hex("Rojo 🔥"))
      assert Draw.light_color?(Draw.color_hex("Gris 🐘"))
    end

    test "nil para etiquetas fuera de la paleta" do
      assert Draw.color_hex("Plateado") == nil
      assert Draw.color_hex(nil) == nil
    end
  end

  defp base_prefixes(names \\ @base_color_names) do
    Enum.map(names, &"#{&1} ")
  end
end
