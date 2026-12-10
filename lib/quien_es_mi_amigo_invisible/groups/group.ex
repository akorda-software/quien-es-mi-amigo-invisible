defmodule QuienEsMiAmigoInvisible.Groups.Group do
  @moduledoc """
  Un grupo = un Amigo Invisible concreto (SPEC sección 3).

  La modalidad (`:mode`) es **inmutable** tras crear el grupo y el estado
  (`:status`) solo lo transiciona el contexto:

    * `"invitando"` — lobby: invitar, aceptar, bloqueos, sortear.
    * `"sorteado"` — sorteo hecho; solo fecha/lugar editables y reparación.
    * `"cancelado"` — terminal, solo desde `"invitando"`.

  `archived_at` es una capa opcional sobre `"sorteado"` que solo oculta el
  grupo de la lista principal sin borrar chats.
  """

  use Ecto.Schema
  import Ecto.Changeset

  @modes ~w(clasica ciega)
  @statuses ~w(invitando sorteado cancelado)
  @currencies ~w(EUR USD GBP)

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "groups" do
    field :creator_user_id, :integer
    field :name, :string
    field :mode, :string
    field :status, :string, default: "invitando"
    field :budget_enabled, :boolean, default: false
    field :budget_amount, :decimal
    field :budget_currency, :string, default: "EUR"
    field :date_enabled, :boolean, default: false
    field :exchange_date, :date
    field :exchange_place, :string
    field :welcome_message, :string
    field :wishlist_enabled, :boolean, default: false
    field :drawn_at, :utc_datetime
    field :archived_at, :utc_datetime
    field :reminder_sent_on, :date
    # Idioma de invitaciones y notificaciones del juego; lo fija el
    # contexto al crear (locale del dominio del creador).
    field :locale, :string, default: "es"
    # Enlace de invitación (/join/<token>); nil = sin enlace. Lo gestiona
    # el contexto (Groups.invite_link/2 y reset_invite_link/2).
    field :invite_token, :string
    # Imagen de vista previa del enlace (PNG) y resumen de lo que muestra.
    # Se carga solo al servirla (ver Groups.invite_image/1).
    field :invite_image, :binary, load_in_query: false
    field :invite_image_key, :string

    timestamps(type: :utc_datetime)
  end

  @doc """
  Changeset de creación (SPEC 3.1). `creator_user_id` y `locale` se fijan
  por el contexto con las opciones `:creator_user_id` y `:locale`, nunca
  por attrs.
  """
  def create_changeset(group, attrs, opts \\ []) do
    group
    |> cast(attrs, [
      :name,
      :mode,
      :budget_enabled,
      :budget_amount,
      :budget_currency,
      :date_enabled,
      :exchange_date,
      :exchange_place,
      :welcome_message,
      :wishlist_enabled
    ])
    |> put_change(:creator_user_id, Keyword.get(opts, :creator_user_id))
    |> put_locale(Keyword.get(opts, :locale))
    |> validate_required([:name, :mode])
    |> update_change(:name, &normalize_name/1)
    |> validate_inclusion(:mode, @modes, message: "debe ser clásica o ciega")
    |> validate_length(:name, min: 3, max: 60, message: "debe tener entre 3 y 60 caracteres")
    |> validate_inclusion(:status, @statuses)
    |> validate_optional_fields()
    |> foreign_key_constraint(:creator_user_id)
  end

  defp put_locale(changeset, locale) when locale in ~w(es en),
    do: put_change(changeset, :locale, locale)

  defp put_locale(changeset, _), do: changeset

  @editables [
    :name,
    :mode,
    :budget_enabled,
    :budget_amount,
    :budget_currency,
    :date_enabled,
    :exchange_date,
    :exchange_place,
    :welcome_message,
    :wishlist_enabled
  ]

  @doc """
  Changeset de edición según el estado (SPEC 3.1 y 3.2):

    * `"invitando"`: nombre, presupuesto, fecha/lugar, mensaje de
      bienvenida y activación de wishlist.
    * `"sorteado"`: solo fecha/lugar de entrega.
    * `"cancelado"`: nada editable.

  La modalidad no se castea nunca (inmutable) y cualquier intento de
  cambiar un campo no permitido en el estado actual (incluida la
  modalidad) añade error en vez de ignorarse en silencio.
  """
  def update_changeset(group, attrs) do
    fields = editable_fields(group.status)

    group
    |> cast(attrs, fields)
    |> reject_disallowed_changes(group, attrs, @editables -- fields)
    |> update_change(:name, &normalize_name/1)
    |> validate_required(:name, message: "no puede estar vacío")
    |> validate_length(:name, min: 3, max: 60, message: "debe tener entre 3 y 60 caracteres")
    |> validate_optional_fields()
  end

  defp editable_fields("invitando") do
    [
      :name,
      :budget_enabled,
      :budget_amount,
      :budget_currency,
      :date_enabled,
      :exchange_date,
      :exchange_place,
      :welcome_message,
      :wishlist_enabled
    ]
  end

  defp editable_fields("sorteado"), do: [:exchange_date, :exchange_place]
  defp editable_fields(_cancelled), do: []

  defp reject_disallowed_changes(changeset, group, attrs, disallowed) do
    Enum.reduce(disallowed, changeset, fn field, changeset ->
      attempted = attrs_value(attrs, field)

      if attempted != nil and attempted != Map.get(group, field) do
        add_error(changeset, field, "no es editable en este estado del grupo")
      else
        changeset
      end
    end)
  end

  defp attrs_value(attrs, field) when is_map(attrs) do
    Map.get(attrs, field) || Map.get(attrs, Atom.to_string(field))
  end

  defp validate_optional_fields(changeset) do
    changeset
    |> validate_budget()
    |> validate_exchange()
    |> validate_length(:exchange_place,
      max: 200,
      message: "debe tener como máximo 200 caracteres"
    )
    |> validate_length(:welcome_message,
      max: 500,
      message: "debe tener como máximo 500 caracteres"
    )
  end

  defp validate_budget(changeset) do
    if get_field(changeset, :budget_enabled) do
      changeset
      |> validate_required([:budget_amount], message: "falta el importe del presupuesto")
      |> validate_number(:budget_amount, greater_than: 0, message: "debe ser mayor que cero")
      |> validate_inclusion(:budget_currency, @currencies, message: "moneda no soportada")
    else
      delete_change(changeset, :budget_amount)
    end
  end

  defp validate_exchange(changeset) do
    if get_field(changeset, :date_enabled) do
      validate_required(changeset, [:exchange_date], message: "falta la fecha de entrega")
    else
      changeset
      |> delete_change(:exchange_date)
      |> delete_change(:exchange_place)
    end
  end

  defp normalize_name(nil), do: nil

  defp normalize_name(name) when is_binary(name) do
    name |> String.trim() |> String.replace(~r/\s+/, " ")
  end
end
