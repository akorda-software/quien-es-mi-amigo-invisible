defmodule QuienEsMiAmigoInvisible.QuickDraws.Participant do
  @moduledoc """
  Un nombre de un sorteo rápido. `receiver_id` es a quién regala (el
  secreto); `claim_hash`/`claimed_at` dicen que alguien ya ha descubierto
  este nombre. Se insertan todos de una vez con el sorteo ya hecho (ver
  `QuienEsMiAmigoInvisible.QuickDraws.create_draw/2`).

  `wishlist` la escribe quien descubrió este nombre y solo la lee quien le
  regala. Cifrada en reposo, como las wishlists de los grupos.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @max_wishlist_length 1000

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "quick_draw_participants" do
    field :name, :string
    field :position, :integer
    field :claim_hash, :binary, redact: true
    field :claimed_at, :utc_datetime
    field :wishlist, QuienEsMiAmigoInvisible.Encrypted.Text, redact: true

    belongs_to :quick_draw, QuienEsMiAmigoInvisible.QuickDraws.QuickDraw
    belongs_to :receiver, __MODULE__
  end

  def max_wishlist_length, do: @max_wishlist_length

  @doc "Lista de deseos propia: texto libre opcional (vacío = sin lista)."
  def wishlist_changeset(participant, attrs) do
    participant
    |> cast(attrs, [:wishlist])
    |> update_change(:wishlist, &trim_optional/1)
    # Sin message: el límite viaja como %{count} y así se traduce.
    |> validate_length(:wishlist, max: @max_wishlist_length)
  end

  defp trim_optional(nil), do: nil

  defp trim_optional(text) do
    case String.trim(text) do
      "" -> nil
      trimmed -> trimmed
    end
  end
end
