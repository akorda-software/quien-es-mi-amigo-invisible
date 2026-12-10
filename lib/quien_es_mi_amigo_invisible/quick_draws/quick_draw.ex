defmodule QuienEsMiAmigoInvisible.QuickDraws.QuickDraw do
  @moduledoc """
  Sorteo rápido: un amigo invisible sin cuentas ni emails.

  Se sortea en el momento de crearlo y no se puede cambiar. Lo público es
  el `slug` (`/s/<slug>`): nombre, presupuesto, fecha, notas y la lista de
  nombres. A quién regala cada uno solo lo ve quien descubre ese nombre
  (ver `QuienEsMiAmigoInvisible.QuickDraws`).

  Del formulario llegan dos campos virtuales:

    * `participants`: lista de nombres. Cada casilla puede traer varios
      separados por comas, punto y coma o saltos de línea (pegados de
      WhatsApp); `participant_names/1` los deja limpios.
    * `exclusions`: bloqueos `%{"giver", "receiver", "both"}` por nombre
      ("giver no regala a receiver"; con `both`, tampoco al revés). Solo
      sirven para sortear: no se guardan.

  `slug`, `admin_key_hash`, `locale`, `expires_on` y `creator_key` los
  pone el contexto, nunca los attrs.
  """

  use Ecto.Schema
  import Ecto.Changeset

  alias QuienEsMiAmigoInvisible.Groups.Draw
  alias QuienEsMiAmigoInvisible.QuickDraws.Participant

  @currencies ~w(EUR USD GBP MXN ARS CLP COP)
  @min_participants 3
  @max_participants 50
  @max_participant_name 40
  @max_exclusions 100

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "quick_draws" do
    field :slug, :string
    field :admin_key_hash, :binary, redact: true
    field :name, :string
    field :budget_amount, :decimal
    field :budget_currency, :string, default: "EUR"
    field :exchange_date, :date
    field :exchange_place, :string
    field :notes, :string
    field :locale, :string, default: "es"
    field :expires_on, :date
    field :creator_key, :binary, redact: true
    field :share_image, :binary, load_in_query: false
    field :share_image_key, :string
    field :participants, {:array, :string}, virtual: true, default: []
    field :exclusions, {:array, :map}, virtual: true, default: []

    has_many :participant_rows, Participant, preload_order: [asc: :position]

    timestamps(type: :utc_datetime)
  end

  def currencies, do: @currencies
  def min_participants, do: @min_participants
  def max_participants, do: @max_participants

  @doc "Changeset del formulario de creación (también para validar en vivo)."
  def create_changeset(draw, attrs) do
    draw
    |> cast(normalize_attrs(attrs), [
      :name,
      :budget_amount,
      :budget_currency,
      :exchange_date,
      :exchange_place,
      :notes,
      :participants,
      :exclusions
    ])
    |> update_change(:name, &squish/1)
    |> update_change(:exchange_place, &squish/1)
    |> update_change(:notes, &String.trim/1)
    |> update_change(:budget_amount, &round_budget/1)
    |> validate_required(:name, message: "no puede estar vacío")
    |> validate_length(:name, min: 3, max: 60, message: "debe tener entre 3 y 60 caracteres")
    |> validate_number(:budget_amount,
      greater_than: 0,
      less_than: 10_000_000,
      message: "debe ser mayor que cero"
    )
    |> validate_inclusion(:budget_currency, @currencies, message: "moneda no soportada")
    |> validate_length(:exchange_place, max: 120, message: "es demasiado largo")
    |> validate_length(:notes, max: 500, message: "debe tener como máximo 500 caracteres")
    |> validate_participants()
    |> validate_exclusions()
  end

  # Céntimos como mucho. Solo dentro del rango válido: redondear 1e999999
  # a dos decimales crearía un número enorme (validate_number lo rechaza).
  defp round_budget(%Decimal{} = amount) do
    if Decimal.gt?(amount, 0) and Decimal.lt?(amount, 10_000_000),
      do: amount |> Decimal.round(2) |> Decimal.normalize(),
      else: amount
  end

  defp round_budget(amount), do: amount

  # Los formularios mandan listas como mapas indexados ("0" => …): se
  # ordenan por índice y se convierten en listas.
  defp normalize_attrs(attrs) when is_map(attrs) do
    attrs
    |> normalize_list("participants")
    |> normalize_list("exclusions")
  end

  defp normalize_list(attrs, key) do
    case Map.get(attrs, key) do
      %{} = indexed ->
        list =
          indexed
          |> Enum.sort_by(fn {index, _} -> index_to_int(index) end)
          |> Enum.map(fn {_, value} -> value end)

        Map.put(attrs, key, list)

      _ ->
        attrs
    end
  end

  defp index_to_int(index) when is_integer(index), do: index

  defp index_to_int(index) do
    case Integer.parse(to_string(index)) do
      {int, _} -> int
      :error -> 0
    end
  end

  @doc """
  Nombres de los participantes tal y como se guardarán: cada entrada se
  parte por comas, punto y coma o saltos de línea, sin espacios de más y
  sin vacíos. Acepta una lista o un texto.
  """
  def participant_names(list) when is_list(list) do
    Enum.flat_map(list, &participant_names/1)
  end

  def participant_names(text) when is_binary(text) do
    text
    |> String.split(~r/[\n\r,;]+/u)
    |> Enum.map(&squish/1)
    |> Enum.reject(&(&1 in [nil, ""]))
  end

  def participant_names(_other), do: []

  @doc "Clave para comparar nombres (sin mayúsculas ni tildes)."
  def name_key(name) do
    name
    |> String.normalize(:nfd)
    |> String.replace(~r/\p{Mn}/u, "")
    |> String.downcase()
  end

  @doc """
  Bloqueos completos como pares de posiciones `{giver, receiver}` sobre
  `names` (con `both`, los dos sentidos). Se saltan las filas vacías o
  con nombres que no están en la lista.
  """
  def exclusion_pairs(names, exclusions) do
    index = names |> Enum.with_index() |> Map.new(fn {name, i} -> {name_key(name), i} end)

    exclusions
    |> List.wrap()
    |> Enum.flat_map(fn rule ->
      giver = Map.get(index, rule_key(rule, "giver"))
      receiver = Map.get(index, rule_key(rule, "receiver"))

      cond do
        is_nil(giver) or is_nil(receiver) or giver == receiver -> []
        both?(rule) -> [{giver, receiver}, {receiver, giver}]
        true -> [{giver, receiver}]
      end
    end)
    |> Enum.uniq()
  end

  defp rule_key(rule, field) do
    case rule_value(rule, field) do
      "" -> nil
      name -> name_key(name)
    end
  end

  defp rule_value(rule, field) when is_map(rule) do
    (Map.get(rule, field) || Map.get(rule, field_atom(field)) || "")
    |> to_string()
    |> squish()
  end

  defp rule_value(_rule, _field), do: ""

  defp field_atom("giver"), do: :giver
  defp field_atom("receiver"), do: :receiver

  defp both?(rule) when is_map(rule),
    do: (Map.get(rule, "both") || Map.get(rule, :both)) in [true, "true", "on"]

  defp validate_participants(changeset) do
    names = participant_names(get_field(changeset, :participants))
    count = length(names)

    cond do
      count < @min_participants ->
        add_error(changeset, :participants, "hacen falta al menos 3 personas")

      count > @max_participants ->
        add_error(changeset, :participants, "como máximo 50 personas")

      long = Enum.find(names, &(String.length(&1) > @max_participant_name)) ->
        add_error(changeset, :participants, "«%{name}» es demasiado largo (máximo 40)",
          name: String.slice(long, 0, 20) <> "…"
        )

      repeated = first_repeated(names) ->
        add_error(
          changeset,
          :participants,
          "«%{name}» está repetido: añade una inicial para distinguirlos",
          name: repeated
        )

      true ->
        changeset
    end
  end

  # Solo se comprueban si la lista de nombres ya es válida.
  defp validate_exclusions(%{errors: errors} = changeset) do
    if Keyword.has_key?(errors, :participants) do
      changeset
    else
      names = participant_names(get_field(changeset, :participants))
      rules = Enum.reject(get_field(changeset, :exclusions) || [], &blank_rule?/1)
      known = MapSet.new(names, &name_key/1)

      cond do
        length(rules) > @max_exclusions ->
          add_error(changeset, :exclusions, "demasiados bloqueos")

        Enum.any?(rules, &(rule_key(&1, "giver") == nil or rule_key(&1, "receiver") == nil)) ->
          add_error(changeset, :exclusions, "elige las dos personas de cada bloqueo")

        Enum.any?(rules, &(rule_key(&1, "giver") == rule_key(&1, "receiver"))) ->
          add_error(changeset, :exclusions, "un bloqueo necesita dos personas distintas")

        missing = unknown_name(rules, known) ->
          add_error(changeset, :exclusions, "«%{name}» ya no está en la lista", name: missing)

        not Draw.feasible?(Enum.to_list(0..(length(names) - 1)), exclusion_pairs(names, rules)) ->
          add_error(
            changeset,
            :exclusions,
            "con estos bloqueos no hay forma de sortear: quita alguno"
          )

        true ->
          put_change(changeset, :exclusions, rules)
      end
    end
  end

  defp blank_rule?(rule),
    do: rule_value(rule, "giver") == "" and rule_value(rule, "receiver") == ""

  defp unknown_name(rules, known) do
    Enum.find_value(rules, fn rule ->
      Enum.find_value(["giver", "receiver"], fn field ->
        if not MapSet.member?(known, rule_key(rule, field)), do: rule_value(rule, field)
      end)
    end)
  end

  defp first_repeated(names) do
    names
    |> Enum.reduce_while(MapSet.new(), fn name, seen ->
      key = name_key(name)
      if MapSet.member?(seen, key), do: {:halt, name}, else: {:cont, MapSet.put(seen, key)}
    end)
    |> case do
      %MapSet{} -> nil
      name -> name
    end
  end

  defp squish(nil), do: nil
  defp squish(text), do: text |> String.trim() |> String.replace(~r/\s+/u, " ")
end
