defmodule QuienEsMiAmigoInvisible.Push.Subscription do
  @moduledoc """
  Suscripción Web Push de un navegador. `endpoint` la identifica (único);
  `p256dh` y `auth` son las claves del navegador para cifrar el aviso.
  `user_id` lo fija el contexto, nunca los params.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "push_subscriptions" do
    field :user_id, :integer
    field :endpoint, :string
    field :p256dh, :string
    field :auth, :string
    field :locale, :string, default: "es"

    timestamps(type: :utc_datetime)
  end

  @doc false
  def changeset(subscription, attrs) do
    subscription
    |> cast(attrs, [:endpoint, :p256dh, :auth])
    |> validate_required([:endpoint, :p256dh, :auth])
    |> validate_length(:endpoint, max: 2048)
    |> validate_format(:endpoint, ~r{\Ahttps://}, message: "debe ser https")
    |> validate_length(:p256dh, max: 255)
    |> validate_length(:auth, max: 255)
    |> validate_key(:p256dh, 65)
    |> validate_key(:auth, 16)
  end

  # Claves en base64url con la longitud exacta que exige Web Push.
  defp validate_key(changeset, field, bytes) do
    validate_change(changeset, field, fn ^field, value ->
      case Base.url_decode64(value, padding: false) do
        {:ok, decoded} when byte_size(decoded) == bytes -> []
        _ -> [{field, "no es una clave válida"}]
      end
    end)
  end
end
