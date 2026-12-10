defmodule QuienEsMiAmigoInvisible.Accounts.User do
  use Ecto.Schema
  import Ecto.Changeset

  @name_length_range 2..60

  schema "users" do
    field :email, :string
    field :name, :string
    field :password, :string, virtual: true, redact: true
    field :hashed_password, :string, redact: true
    field :confirmed_at, :utc_datetime
    field :authenticated_at, :utc_datetime, virtual: true
    # Idioma de los emails de cuenta; lo fija la app (locale del dominio
    # de registro), no el usuario por attrs.
    field :preferred_locale, :string, default: "es"

    timestamps(type: :utc_datetime)
  end

  @doc """
  A user changeset for registration with email, name and password.

  ## Options

    * `:hash_password` - Hashes the password so it can be stored securely
      in the database. Set to `false` when using this changeset only for
      live validations. Defaults to `true`.
    * `:locale` - Idioma preferido del usuario (emails). Se fija por
      código con `put_change`, nunca por attrs del formulario.
  """
  def registration_changeset(user, attrs, opts \\ []) do
    user
    |> cast(attrs, [:email, :name, :password])
    |> validate_email(opts)
    |> validate_name()
    # El formulario de registro siempre envía `password_confirmation`, así
    # que en la web repetirla es obligatorio; sin ese campo (fixtures,
    # altas internas) no se exige.
    |> validate_confirmation(:password, message: "no coincide con la contraseña")
    |> validate_password(opts)
    |> put_preferred_locale(opts)
  end

  defp put_preferred_locale(changeset, opts) do
    case Keyword.get(opts, :locale) do
      locale when locale in ~w(es en) -> put_change(changeset, :preferred_locale, locale)
      _other -> changeset
    end
  end

  @doc """
  A user changeset for registering or changing the email.

  It requires the email to change otherwise an error is added.

  ## Options

    * `:validate_unique` - Set to false if you don't want to validate the
      uniqueness of the email, useful when displaying live validations.
      Defaults to `true`.
  """
  def email_changeset(user, attrs, opts \\ []) do
    user
    |> cast(attrs, [:email])
    |> validate_email(opts)
  end

  @doc """
  A user changeset for editing the visible profile (name).
  """
  def profile_changeset(user, attrs) do
    user
    |> cast(attrs, [:name])
    |> validate_name()
  end

  defp validate_email(changeset, opts) do
    changeset =
      changeset
      |> validate_required([:email], message: "no puede estar vacío")
      |> update_change(:email, &normalize_email/1)
      |> validate_format(:email, ~r/^[^@,;\s]+@[^@,;\s]+$/, message: "no parece un email válido")
      |> validate_length(:email, max: 160, message: "es demasiado largo")

    if Keyword.get(opts, :validate_unique, true) do
      changeset
      |> unsafe_validate_unique(:email, QuienEsMiAmigoInvisible.Repo,
        message: "ya tiene una cuenta asociada"
      )
      |> unique_constraint(:email, message: "ya tiene una cuenta asociada")
      |> validate_email_changed()
    else
      changeset
    end
  end

  defp normalize_email(email) when is_binary(email) do
    email
    |> String.trim()
    |> String.downcase()
  end

  defp validate_email_changed(changeset) do
    if get_field(changeset, :email) && get_change(changeset, :email) == nil do
      add_error(changeset, :email, "no ha cambiado")
    else
      changeset
    end
  end

  defp validate_name(changeset) do
    changeset
    |> update_change(:name, &normalize_name/1)
    |> validate_required([:name], message: "no puede estar vacío")
    |> validate_length(:name, min: 2, max: 60, message: "debe tener entre 2 y 60 caracteres")
  end

  defp normalize_name(name) when is_binary(name) do
    name
    |> String.trim()
    |> String.replace(~r/\s+/, " ")
  end

  @doc """
  A user changeset for changing the password.

  It is important to validate the length of the password, as long passwords may
  be very expensive to hash for certain algorithms.

  ## Options

    * `:hash_password` - Hashes the password so it can be stored securely
      in the database and ensures the password field is cleared to prevent
      leaks in the logs. If password hashing is not needed and clearing the
      password field is not desired (like when using this changeset for
      validations on a LiveView form), this option can be set to `false`.
      Defaults to `true`.
  """
  def password_changeset(user, attrs, opts \\ []) do
    user
    |> cast(attrs, [:password])
    |> validate_confirmation(:password, message: "no coincide con la contraseña")
    |> validate_password(opts)
  end

  defp validate_password(changeset, opts) do
    changeset
    |> validate_required([:password], message: "no puede estar vacía")
    |> validate_length(:password,
      min: 8,
      max: 72,
      message: "debe tener entre 8 y 72 caracteres"
    )
    |> validate_format(:password, ~r/\p{L}/u, message: "debe incluir al menos una letra")
    |> validate_format(:password, ~r/\d/, message: "debe incluir al menos un número")
    |> maybe_hash_password(opts)
  end

  defp maybe_hash_password(changeset, opts) do
    hash_password? = Keyword.get(opts, :hash_password, true)
    password = get_change(changeset, :password)

    if hash_password? && password && changeset.valid? do
      changeset
      # If using Bcrypt, then further validate it is at most 72 bytes long
      |> validate_length(:password, max: 72, count: :bytes)
      # Hashing could be done with `Ecto.Changeset.prepare_changes/2`, but that
      # would keep the database transaction open longer and hurt performance.
      |> put_change(:hashed_password, Bcrypt.hash_pwd_salt(password))
      |> delete_change(:password)
    else
      changeset
    end
  end

  @doc """
  A changeset for creating an account from a verified Google identity.

  The email arrives already verified by Google, so the account starts
  confirmed and without a password (it can be set later from settings).
  Opción `:locale`: idioma preferido para los emails de la cuenta.
  """
  def google_registration_changeset(user, attrs, opts \\ []) do
    email = normalize_email(attrs[:email] || attrs["email"])

    changeset =
      user
      |> change(
        email: email,
        name: name_from_google(attrs[:name] || attrs["name"]),
        hashed_password: nil,
        confirmed_at: DateTime.utc_now(:second)
      )
      |> unique_constraint(:email, message: "ya tiene una cuenta asociada")

    case Keyword.get(opts, :locale) do
      locale when locale in ~w(es en) -> put_change(changeset, :preferred_locale, locale)
      _other -> changeset
    end
  end

  # El email es privado (SPEC 2.2): el nombre visible nunca se deriva de
  # su local-part. Sin un nombre utilizable de Google se usa un genérico
  # válido; el usuario puede cambiarlo desde su perfil.
  @default_google_name "Participante"

  defp name_from_google(name) when is_binary(name) do
    normalized = normalize_name(name)

    if String.length(normalized) in @name_length_range do
      normalized
    else
      @default_google_name
    end
  end

  defp name_from_google(_name), do: @default_google_name

  @doc """
  Confirms an unconfirmed account after Google verified the email.

  El registro original nunca demostró la propiedad del email, así que al
  vincular la cuenta con Google se confirma y se descarta la contraseña
  previa (pudo elegirla quien pre-registró el email): el acceso anterior
  queda revocado junto con todos sus tokens.
  """
  def google_confirm_changeset(%QuienEsMiAmigoInvisible.Accounts.User{} = user) do
    change(user, confirmed_at: DateTime.utc_now(:second), hashed_password: nil)
  end

  @doc """
  Confirms the account by setting `confirmed_at`.
  """
  def confirm_changeset(user) do
    now = DateTime.utc_now(:second)
    change(user, confirmed_at: now)
  end

  @doc """
  Verifies the password.

  If there is no user or the user doesn't have a password, we call
  `Bcrypt.no_user_verify/0` to avoid timing attacks.
  """
  def valid_password?(
        %QuienEsMiAmigoInvisible.Accounts.User{hashed_password: hashed_password},
        password
      )
      when is_binary(hashed_password) and byte_size(password) > 0 do
    Bcrypt.verify_pass(password, hashed_password)
  end

  def valid_password?(_, _) do
    Bcrypt.no_user_verify()
    false
  end
end
