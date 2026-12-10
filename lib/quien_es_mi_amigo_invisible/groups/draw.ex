defmodule QuienEsMiAmigoInvisible.Groups.Draw do
  @moduledoc """
  Algoritmo puro del Amigo Invisible (SPEC secciones 6, 7 y 8).

  Funciones sin estado, sin DB y sin dependencias de la web:

    * `draw/2` — derangement aleatorio con exclusiones direccionales.
    * `feasible?/2` — si existe al menos un sorteo válido.
    * `repair/2` — reparación de cadena por abandono (sección 7).
    * `colors/2` — colores secretos únicos para la modalidad ciega (sección 8),
      en el idioma del grupo.

  El sorteo se resuelve como un **matching perfecto bipartito** (givers ×
  receivers) con caminos aumentantes randomizados (Kuhn), O(V·E): se
  baraja el orden de los givers y cada lista de adyacencia antes de la
  fase voraz y de la fase de aumentos. Con ello todo matching permitido
  tiene probabilidad positiva de salir y no hay sesgo por orden fijo de
  entrada (no se garantiza distribución uniforme exacta, que el SPEC no
  exige).

  Contrato de errores:

    * Errores de contrato de entrada (miembros duplicados o vacíos,
      exclusiones malformadas, auto-exclusiones, referencias a miembros
      desconocidas, mapa de asignaciones inválido) lanzan `ArgumentError`.
    * La imposibilidad matemática del sorteo (`{:error, :impossible}`) y
      los casos de reparación (`{:error, :leaver_not_found | :reciprocal_cycle
      | :too_few_participants}`) son resultados del dominio y viajan en
      el tuple de retorno.

  El mínimo de 3 miembros (SPEC 6.1) y el resto de precondiciones del
  sorteo son responsabilidad del contexto de grupos; estas funciones son
  puras y operan con cualquier tamaño.

  La aleatoriedad usa `:rand` del proceso llamante: quien quiera
  reproducibilidad puede fijar la semilla con `:rand.seed/2`.
  """

  @type member :: term()
  @type exclusion :: {member(), member()}
  @type assignments :: %{member() => member()}

  # Paleta por idioma. El color se guarda ya escrito en el idioma del grupo
  # (como los mensajes de sistema): quien regala y quien recibe tienen que
  # leer la misma palabra en la etiqueta del regalo.

  @base_colors [
    %{emoji: "🔥", es: "Rojo", hex: "#E23B2E", en: "Red"},
    %{emoji: "🌊", es: "Azul", hex: "#2F6FE0", en: "Blue"},
    %{emoji: "💚", es: "Verde", hex: "#2E9E4F", en: "Green"},
    %{emoji: "⭐", es: "Amarillo", hex: "#F5C518", en: "Yellow"},
    %{emoji: "🍊", es: "Naranja", hex: "#F28A1E", en: "Orange"},
    %{emoji: "🍇", es: "Morado", hex: "#7B3FB8", en: "Purple"},
    %{emoji: "🌸", es: "Rosa", hex: "#F29BC0", en: "Pink"},
    %{emoji: "🦋", es: "Turquesa", hex: "#1FC0B5", en: "Turquoise"},
    %{emoji: "🐻", es: "Marrón", hex: "#8B5A2B", en: "Brown"},
    %{emoji: "🌺", es: "Fucsia", hex: "#E0288F", en: "Magenta"},
    %{emoji: "🐘", es: "Gris", hex: "#8E8E8E", en: "Gray"},
    %{emoji: "☁️", es: "Blanco", hex: "#F7F5EF", en: "White"}
  ]

  @modifiers [
    %{emoji: "✨", es: "brillante", tone: :bright, en: "Bright"},
    %{emoji: "🌙", es: "oscuro", tone: :dark, en: "Dark"},
    %{emoji: "☀️", es: "claro", tone: :light, en: "Light"},
    %{emoji: "🎆", es: "neón", tone: :neon, en: "Neon"},
    %{emoji: "🍬", es: "pastel", tone: :pastel, en: "Pastel"}
  ]

  @max_color_members 50

  @doc """
  Sortea un derangement aleatorio respetando las exclusiones direccionales.

  `exclusions` es una lista de tuplas `{giver, receiver}` que significa
  "giver no puede regalar a receiver" (direccional: `{a, b}` no bloquea
  `b → a`). Las tuplas duplicadas son idempotentes. Nadie se regala a sí
  mismo por definición.

  Devuelve `{:ok, %{giver => receiver}}` con la asignación completa, o
  `{:error, :impossible}` si no existe ningún matching perfecto.

  ## Ejemplos

      # :bruno no puede regalar a :ana (direccional, no bloquea :ana → :bruno)
      {:ok, assignments} = Draw.draw([:ana, :bruno, :carla], [bruno: :ana])

      # :a no puede regalar a nadie más
      Draw.draw([:a, :b, :c], [{:a, :b}, {:a, :c}])
      {:error, :impossible}

  Lanza `ArgumentError` si la entrada está malformada (ver moduledoc).
  """
  @spec draw([member()], [exclusion()]) :: {:ok, assignments()} | {:error, :impossible}
  def draw(member_ids, exclusions \\ []) do
    {members, blocked} = parse_input!(member_ids, exclusions)

    case perfect_matching(members, blocked) do
      {:ok, matching} -> {:ok, matching}
      :error -> {:error, :impossible}
    end
  end

  @doc """
  Devuelve `true` si existe al menos un sorteo válido con esos miembros y
  exclusiones, `false` en caso contrario.

  Misma entrada y misma validación que `draw/2`. Sirve para avisar en el
  lobby antes de sortear (SPEC 6.3) sin exponer solución parcial alguna.
  """
  @spec feasible?([member()], [exclusion()]) :: boolean()
  def feasible?(member_ids, exclusions \\ []) do
    {members, blocked} = parse_input!(member_ids, exclusions)

    case perfect_matching(members, blocked) do
      {:ok, _matching} -> true
      :error -> false
    end
  end

  @doc """
  Reparación de cadena por abandono (SPEC 7.1): sea `L` quien se va, `P`
  quien regalaba a `L` y `Q` a quien regalaba `L`, la nueva asignación es
  `P → Q` y el resto queda intacto. No se re-sortea nada y no se aplican
  las exclusiones del sorteo original a la reparación.

  Devuelve `{:ok, repaired, %{giver_id: P, receiver_id: Q}}`.

  Errores del dominio:

    * `{:error, :leaver_not_found}` — `leaver_id` no participa en el sorteo.
    * `{:error, :reciprocal_cycle}` — `L` estaba en un ciclo de dos
      (`P → L` y `L → P`), por lo que la reparación produciría el
      auto-regalo `P → P`; se rechaza sin tocar el mapa (incluye el caso
      de un grupo de 2).
    * `{:error, :too_few_participants}` — la reparación dejaría menos de
      2 participantes activos. Guarda defensiva: para asignaciones
      válidas el caso ya queda cubierto por `:reciprocal_cycle`.

  ## Ejemplo

      assignments = %{a: :b, b: :c, c: :a}

      Draw.repair(assignments, :b)
      {:ok, %{a: :c, c: :a}, %{giver_id: :a, receiver_id: :c}}

  Lanza `ArgumentError` si `assignments` no es un sorteo válido (mapa
  giver => receiver, permutación sin auto-regalos, mínimo 2 pares).
  """
  @spec repair(assignments(), member()) ::
          {:ok, assignments(), %{giver_id: member(), receiver_id: member()}}
          | {:error, :leaver_not_found | :reciprocal_cycle | :too_few_participants}
  def repair(assignments, leaver_id) when is_map(assignments) do
    validate_assignments!(assignments)

    case find_giver_of(assignments, leaver_id) do
      nil ->
        {:error, :leaver_not_found}

      giver ->
        receiver = Map.fetch!(assignments, leaver_id)

        cond do
          giver == receiver ->
            {:error, :reciprocal_cycle}

          map_size(assignments) - 1 < 2 ->
            {:error, :too_few_participants}

          true ->
            repaired =
              assignments
              |> Map.delete(leaver_id)
              |> Map.put(giver, receiver)

            {:ok, repaired, %{giver_id: giver, receiver_id: receiver}}
        end
    end
  end

  def repair(assignments, _leaver_id) do
    raise ArgumentError,
          "se esperaba un mapa de asignaciones giver => receiver, recibido: #{inspect(assignments)}"
  end

  @doc """
  Asigna a cada miembro un color secreto único para la modalidad ciega
  (SPEC 8.2), hasta `#{@max_color_members}` miembros.

  Los colores son legibles (base como "Rojo 🔥" y, agotadas las 12 bases,
  variantes compuestas como "Rojo brillante ✨") y la asignación es
  aleatoria: ni el orden de la lista ni el alfabeto predicen qué color
  recibe cada miembro.

  `locale` es el idioma del grupo (`"es"` o `"en"`; cualquier otro valor
  cae en español): en inglés salen "Purple 🍇" o "Dark purple 🌙". Con la
  misma semilla, el reparto es el mismo en los dos idiomas.

  Este mapa es el secreto del grupo: nunca debe viajar completo a web,
  HTML ni emails; el contexto solo expone a cada usuario su color propio
  y su color destino.

  Lanza `ArgumentError` con entrada malformada (no lista, vacía,
  duplicados) o con más de `#{@max_color_members}` miembros.
  """
  @spec colors([member()], String.t() | nil) :: %{member() => String.t()}
  def colors(member_ids, locale \\ "es") do
    locale = if locale == "en", do: :en, else: :es
    members = validate_members!(member_ids)
    count = length(members)

    if count > @max_color_members do
      raise ArgumentError,
            "solo hay colores secretos para hasta #{@max_color_members} miembros, recibidos #{count}"
    end

    base_count = length(@base_colors)

    bases = @base_colors |> Enum.map(&base_label(&1, locale)) |> Enum.shuffle()

    combos =
      for color <- @base_colors, modifier <- @modifiers do
        combo_label(color, modifier, locale)
      end
      |> Enum.shuffle()

    selected =
      Enum.take(bases, min(count, base_count)) ++ Enum.take(combos, max(0, count - base_count))

    members
    |> Enum.shuffle()
    |> Enum.zip(selected)
    |> Map.new()
  end

  @doc """
  Color de pantalla (hex `"#rrggbb"`) de una etiqueta de `colors/2`, en
  cualquiera de los dos idiomas: "Fucsia 🌺" o "Dark purple 🌙". Las
  variantes compuestas ajustan el tono base. Devuelve `nil` si la etiqueta
  no es de la paleta.
  """
  @spec color_hex(String.t() | nil) :: String.t() | nil
  def color_hex(label) when is_binary(label) do
    words = label |> String.downcase() |> String.split()

    with %{hex: hex} <- Enum.find(@base_colors, &label_word?(words, &1)) do
      case Enum.find(@modifiers, &label_word?(words, &1)) do
        nil -> hex
        %{tone: tone} -> hex |> hex_to_hsl() |> tone(tone) |> hsl_to_hex()
      end
    end
  end

  def color_hex(_label), do: nil

  defp label_word?(words, entry),
    do: String.downcase(entry.es) in words or String.downcase(entry.en) in words

  defp tone({h, s, l}, :bright), do: {h, min(1.0, s + 0.15), min(l, 0.6)}
  defp tone({h, s, l}, :dark), do: {h, s, l * 0.6}
  defp tone({h, s, l}, :light), do: {h, s, l + (1 - l) * 0.45}
  defp tone({h, s, _l}, :neon), do: {h, if(s == 0, do: 0.0, else: 1.0), 0.55}
  defp tone({h, s, _l}, :pastel), do: {h, min(s, 0.7), 0.82}

  defp hex_to_hsl("#" <> hex) do
    [r, g, b] =
      for <<pair::binary-size(2) <- hex>>, do: String.to_integer(pair, 16) / 255

    max = Enum.max([r, g, b])
    min = Enum.min([r, g, b])
    l = (max + min) / 2
    d = max - min

    if d == 0 do
      {0.0, 0.0, l}
    else
      s = if l > 0.5, do: d / (2 - max - min), else: d / (max + min)

      h =
        cond do
          max == r -> (g - b) / d + if(g < b, do: 6, else: 0)
          max == g -> (b - r) / d + 2
          true -> (r - g) / d + 4
        end

      {h / 6, s, l}
    end
  end

  defp hsl_to_hex({h, s, l}) do
    q = if l < 0.5, do: l * (1 + s), else: l + s - l * s
    p = 2 * l - q

    [h + 1 / 3, h, h - 1 / 3]
    |> Enum.map(fn t -> round(hue_channel(p, q, t) * 255) end)
    |> Enum.map_join(&(&1 |> Integer.to_string(16) |> String.pad_leading(2, "0")))
    |> then(&("#" <> &1))
  end

  defp hue_channel(p, q, t) do
    t = t - Float.floor(t)

    cond do
      t < 1 / 6 -> p + (q - p) * 6 * t
      t < 1 / 2 -> q
      t < 2 / 3 -> p + (q - p) * (2 / 3 - t) * 6
      true -> p
    end
  end

  @doc """
  `true` si sobre `hex` se lee mejor texto oscuro que claro. Usa la
  luminancia relativa WCAG, pero con el corte algo más alto que el empate
  matemático (~0.18): en tonos saturados medios (rojo, fucsia) el blanco
  se lee mucho mejor aunque el ratio WCAG salga parejo.
  """
  @spec light_color?(String.t()) :: boolean()
  def light_color?("#" <> hex) do
    [r, g, b] =
      for <<pair::binary-size(2) <- hex>> do
        c = String.to_integer(pair, 16) / 255
        if c <= 0.03928, do: c / 12.92, else: :math.pow((c + 0.055) / 1.055, 2.4)
      end

    0.2126 * r + 0.7152 * g + 0.0722 * b > 0.26
  end

  defp base_label(color, locale), do: "#{Map.fetch!(color, locale)} #{color.emoji}"

  # El orden cambia con el idioma: "Morado oscuro 🌙" / "Dark purple 🌙".
  defp combo_label(color, modifier, :es), do: "#{color.es} #{modifier.es} #{modifier.emoji}"

  defp combo_label(color, modifier, :en),
    do: "#{modifier.en} #{String.downcase(color.en)} #{modifier.emoji}"

  ## Sorteo: matching perfecto bipartito randomizado (Kuhn, O(V·E))

  defp perfect_matching(members, blocked) do
    adjacency =
      Map.new(members, fn giver ->
        candidates =
          for receiver <- members,
              receiver != giver,
              not MapSet.member?(blocked, {giver, receiver}),
              do: receiver

        {giver, Enum.shuffle(candidates)}
      end)

    {receiver_to_giver, unmatched} =
      Enum.shuffle(members)
      |> Enum.reduce({%{}, []}, fn giver, {matched, unmatched} ->
        case Enum.find(adjacency[giver], &(not Map.has_key?(matched, &1))) do
          nil -> {matched, [giver | unmatched]}
          receiver -> {Map.put(matched, receiver, giver), unmatched}
        end
      end)

    augment_all(Enum.reverse(unmatched), adjacency, receiver_to_giver)
  end

  defp augment_all([], _adjacency, receiver_to_giver) do
    {:ok, invert(receiver_to_giver)}
  end

  defp augment_all([giver | rest], adjacency, receiver_to_giver) do
    case augment(giver, adjacency, receiver_to_giver, MapSet.new()) do
      {:ok, receiver_to_giver} -> augment_all(rest, adjacency, receiver_to_giver)
      {:error, _visited} -> :error
    end
  end

  # Camino aumentante clásico: intenta emparejar `giver` con alguno de sus
  # receivers candidatos, reasignando en cascada a los givers actuales.
  # `visited` (receivers ya probados) se comparte durante todo el intento.
  defp augment(giver, adjacency, receiver_to_giver, visited) do
    augment_candidates(adjacency[giver], giver, adjacency, receiver_to_giver, visited)
  end

  defp augment_candidates([], _giver, _adjacency, _receiver_to_giver, visited),
    do: {:error, visited}

  defp augment_candidates([receiver | rest], giver, adjacency, receiver_to_giver, visited) do
    if MapSet.member?(visited, receiver) do
      augment_candidates(rest, giver, adjacency, receiver_to_giver, visited)
    else
      visited = MapSet.put(visited, receiver)

      case receiver_to_giver do
        %{^receiver => current_giver} ->
          case augment(current_giver, adjacency, receiver_to_giver, visited) do
            {:ok, receiver_to_giver} ->
              {:ok, Map.put(receiver_to_giver, receiver, giver)}

            {:error, visited} ->
              augment_candidates(rest, giver, adjacency, receiver_to_giver, visited)
          end

        _ ->
          {:ok, Map.put(receiver_to_giver, receiver, giver)}
      end
    end
  end

  defp invert(receiver_to_giver) do
    Map.new(receiver_to_giver, fn {receiver, giver} -> {giver, receiver} end)
  end

  ## Validación de entrada

  defp parse_input!(member_ids, exclusions) when is_list(member_ids) and is_list(exclusions) do
    {validate_members!(member_ids), validate_exclusions!(member_ids, exclusions)}
  end

  defp parse_input!(member_ids, exclusions) do
    raise ArgumentError,
          "se esperaba (lista_de_miembros, lista_de_exclusiones {giver, receiver}), " <>
            "recibido: (#{inspect(member_ids)}, #{inspect(exclusions)})"
  end

  defp validate_members!(member_ids) when is_list(member_ids) do
    cond do
      member_ids == [] ->
        raise ArgumentError, "la lista de miembros no puede estar vacía"

      length(member_ids) != length(Enum.uniq(member_ids)) ->
        raise ArgumentError, "la lista de miembros contiene duplicados: #{inspect(member_ids)}"

      true ->
        member_ids
    end
  end

  defp validate_members!(other) do
    raise ArgumentError, "se esperaba una lista de miembros, recibido: #{inspect(other)}"
  end

  defp validate_exclusions!(members, exclusions) do
    member_set = MapSet.new(members)

    Enum.reduce(exclusions, MapSet.new(), fn
      {giver, receiver} = pair, blocked ->
        cond do
          not MapSet.member?(member_set, giver) or not MapSet.member?(member_set, receiver) ->
            raise ArgumentError,
                  "exclusión con miembro desconocido: #{inspect(pair)} (miembros: #{inspect(members)})"

          giver == receiver ->
            raise ArgumentError,
                  "auto-exclusión prohibida (el auto-regalo ya está vetado por definición): #{inspect(pair)}"

          true ->
            MapSet.put(blocked, pair)
        end

      other, _blocked ->
        raise ArgumentError,
              "exclusión malformada, se esperaba una tupla {giver, receiver}: #{inspect(other)}"
    end)
  end

  defp validate_assignments!(assignments) do
    givers = Map.keys(assignments)
    receivers = Enum.map(assignments, fn {_giver, receiver} -> receiver end)

    cond do
      map_size(assignments) < 2 ->
        raise ArgumentError,
              "asignaciones inválidas: se esperan al menos 2 pares giver => receiver"

      Enum.any?(assignments, fn {giver, receiver} -> giver == receiver end) ->
        raise ArgumentError, "asignaciones inválidas: contienen un auto-regalo"

      MapSet.new(receivers) != MapSet.new(givers) ->
        raise ArgumentError,
              "asignaciones inválidas: los receivers no coinciden con los givers (no es una permutación)"

      true ->
        :ok
    end
  end

  defp find_giver_of(assignments, leaver_id) do
    Enum.find_value(assignments, fn {giver, receiver} ->
      if receiver == leaver_id, do: giver
    end)
  end
end
