defmodule QuienEsMiAmigoInvisible.Accounts do
  @moduledoc """
  The Accounts context.

  Cuentas de usuario: email + contraseña con confirmación por email,
  recuperación de contraseña y vinculación con Google OAuth por email
  verificado. Un email normalizado = una cuenta.
  """

  import Ecto.Query, warn: false
  alias Ecto.Changeset
  alias QuienEsMiAmigoInvisible.Repo

  alias QuienEsMiAmigoInvisible.Accounts.{User, UserToken, UserNotifier}

  ## Database getters

  @doc """
  Gets a user by email (case-insensitive thanks to citext).

  ## Examples

      iex> get_user_by_email("foo@example.com")
      %User{}

      iex> get_user_by_email("unknown@example.com")
      nil

  """
  def get_user_by_email(email) when is_binary(email) do
    Repo.get_by(User, email: email |> String.trim() |> String.downcase())
  end

  def get_user_by_email(_), do: nil

  @doc """
  Gets a user by email and password, only if the account is confirmed.

  ## Examples

      iex> get_user_by_email_and_password("foo@example.com", "correct_password")
      %User{}

      iex> get_user_by_email_and_password("foo@example.com", "invalid_password")
      nil

  """
  def get_user_by_email_and_password(email, password)
      when is_binary(email) and is_binary(password) do
    user = get_user_by_email(email)

    cond do
      is_nil(user) ->
        User.valid_password?(nil, password)
        nil

      is_nil(user.confirmed_at) ->
        User.valid_password?(nil, password)
        {:error, :not_confirmed}

      true ->
        if User.valid_password?(user, password), do: user
    end
  end

  @doc """
  Gets a single user.

  Raises `Ecto.NoResultsError` if the User does not exist.

  ## Examples

      iex> get_user!(123)
      %User{}

      iex> get_user!(456)
      ** (Ecto.NoResultsError)

  """
  def get_user!(id), do: Repo.get!(User, id)

  ## User registration

  @doc """
  Registers a user with email, name and password.

  ## Options

    * `:locale` - Idioma preferido del usuario (se persiste en
      `preferred_locale` para los emails de cuenta). Por defecto `"es"`.

  ## Examples

      iex> register_user(%{email: "foo@example.com", name: "Foo", password: "valid password"})
      {:ok, %User{}}

      iex> register_user(%{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def register_user(attrs, opts \\ []) do
    %User{}
    |> User.registration_changeset(attrs, opts)
    |> Repo.insert()
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking user registration changes.

  See `QuienEsMiAmigoInvisible.Accounts.User.registration_changeset/2` for a list of supported options.

  ## Examples

      iex> change_user_registration(%User{})
      %Ecto.Changeset{data: %User{}}

  """
  def change_user_registration(%User{} = user, attrs \\ %{}, opts \\ []) do
    User.registration_changeset(user, attrs, opts)
  end

  ## Google OAuth

  @doc """
  Finds or creates the account for a verified Google identity.

  Vinculación segura por email normalizado: si el email ya tiene cuenta
  (creada con contraseña), se entra en esa misma cuenta. Si estaba sin
  confirmar, el registro previo nunca demostró la propiedad del email
  (posible pre-registro por un tercero), así que Google acaba de
  demostrarla: se confirma la cuenta descartando la contraseña heredada
  y revocando todos sus tokens/sesiones. Si la cuenta ya estaba
  confirmada, el propietario ya demostró el email y se conserva todo.
  Si no existe, se crea una cuenta confirmada y sin contraseña.

  Requires `email` (already verified by Google) and optionally `name`.

  Opción `:locale`: idioma preferido si la cuenta se crea nueva (las
  cuentas existentes conservan el suyo).

  ## Examples

      iex> upsert_google_user(%{email: "foo@example.com", name: "Foo"})
      {:ok, %User{}}

  """
  def upsert_google_user(%{email: email} = attrs, opts \\ []) when is_binary(email) do
    normalized = email |> String.trim() |> String.downcase()

    insert_result =
      %User{}
      |> User.google_registration_changeset(Map.put(attrs, :email, normalized), opts)
      |> Repo.insert(on_conflict: :nothing, conflict_target: :email)

    case insert_result do
      # `on_conflict: :nothing` no devuelve columnas al chocar con el
      # unique index (el id queda sin cargar): otra cuenta ganó la
      # carrera, así que se vincula a ella bajo lock.
      {:ok, %User{id: nil}} ->
        link_verified_google_account(normalized)

      {:ok, user} ->
        {:ok, user}

      {:error, changeset} ->
        {:error, changeset}
    end
  end

  # Vincula el email recién verificado por Google con su cuenta.
  #
  # Se ejecuta en transacción con row lock (`SELECT ... FOR UPDATE`) para
  # que la decisión confirmar/conservar sea atómica frente a registros,
  # confirmaciones o resets concurrentes sobre la misma cuenta.
  defp link_verified_google_account(normalized_email) do
    Repo.transact(fn ->
      case Repo.one(from(u in User, where: u.email == ^normalized_email, lock: "FOR UPDATE")) do
        nil ->
          {:error, :email_conflict}

        %User{confirmed_at: nil} = user ->
          with {:ok, user} <- user |> User.google_confirm_changeset() |> Repo.update(),
               {_count, nil} <-
                 Repo.delete_all(from(UserToken, where: [user_id: ^user.id])) do
            {:ok, user}
          end

        %User{} = user ->
          {:ok, user}
      end
    end)
  end

  ## Profile

  @doc """
  Returns an `%Ecto.Changeset{}` for changing the user visible profile (name).

  ## Examples

      iex> change_user_profile(user)
      %Ecto.Changeset{data: %User{}}

  """
  def change_user_profile(%User{} = user, attrs \\ %{}) do
    User.profile_changeset(user, attrs)
  end

  @doc """
  Updates the user visible profile (name).

  ## Examples

      iex> update_user_profile(user, %{name: "Nuevo nombre"})
      {:ok, %User{}}

      iex> update_user_profile(user, %{name: "x"})
      {:error, %Ecto.Changeset{}}

  """
  def update_user_profile(%User{} = user, attrs) do
    with {:ok, updated} <- user |> User.profile_changeset(attrs) |> Repo.update() do
      # El nombre se muestra en vivo en sus grupos: que recarguen.
      if updated.name != user.name,
        do: QuienEsMiAmigoInvisible.Groups.broadcast_member_renamed(updated)

      {:ok, updated}
    end
  end

  ## Email confirmation

  @doc ~S"""
  Delivers the confirmation email instructions to the given user.

  ## Examples

      iex> deliver_user_confirmation_instructions(user, &url(~p"/users/confirm/#{&1}"))

      {:ok, %{to: ..., body: ...}}

  """
  def deliver_user_confirmation_instructions(%User{} = user, confirmation_url_fun)
      when is_function(confirmation_url_fun, 1) do
    {encoded_token, user_token} = UserToken.build_email_token(user, "confirm")

    Repo.insert!(user_token)
    UserNotifier.deliver_confirmation_instructions(user, confirmation_url_fun.(encoded_token))
  end

  @doc """
  Confirms a user by the given token.

  If the token matches, the user is marked as confirmed and the token is
  deleted. Returns `{:error, :invalid_token}` when the token is unknown
  or expired.
  """
  def confirm_user(token) do
    with {:ok, query} <- UserToken.verify_confirm_token_query(token),
         {%User{confirmed_at: nil} = user, _token} <- Repo.one(query) do
      Repo.transact(fn ->
        with {:ok, %{confirmed_at: confirmed_at} = user} <-
               user |> User.confirm_changeset() |> Repo.update(),
             {_count, _} <-
               Repo.delete_all(from(UserToken, where: [user_id: ^user.id, context: "confirm"])) do
          {:ok, %{user | confirmed_at: confirmed_at}}
        end
      end)
    else
      {_user, _token} -> {:error, :already_confirmed}
      nil -> {:error, :invalid_token}
      :error -> {:error, :invalid_token}
    end
  end

  ## Settings

  @doc """
  Checks whether the user is in sudo mode.

  The user is in sudo mode when the last authentication was done no further
  than 20 minutes ago. The limit can be given as second argument in minutes.
  """
  def sudo_mode?(user, minutes \\ -20)

  def sudo_mode?(%User{authenticated_at: ts}, minutes) when is_struct(ts, DateTime) do
    DateTime.after?(ts, DateTime.utc_now() |> DateTime.add(minutes, :minute))
  end

  def sudo_mode?(_user, _minutes), do: false

  @doc """
  Returns an `%Ecto.Changeset{}` for changing the user email.

  See `QuienEsMiAmigoInvisible.Accounts.User.email_changeset/3` for a list of supported options.

  ## Examples

      iex> change_user_email(user)
      %Ecto.Changeset{data: %User{}}

  """
  def change_user_email(user, attrs \\ %{}, opts \\ []) do
    User.email_changeset(user, attrs, opts)
  end

  @doc """
  Updates the user email using the given token.

  If the token matches, the user email is updated and the token is deleted.
  """
  def update_user_email(user, token) do
    context = "change:#{user.email}"

    Repo.transact(fn ->
      with {:ok, query} <- UserToken.verify_change_email_token_query(token, context),
           %UserToken{sent_to: email} <- Repo.one(query),
           {:ok, user} <- Repo.update(User.email_changeset(user, %{email: email})),
           {_count, _result} <-
             Repo.delete_all(from(UserToken, where: [user_id: ^user.id, context: ^context])) do
        {:ok, user}
      else
        _ -> {:error, :transaction_aborted}
      end
    end)
  end

  @doc ~S"""
  Delivers the update email instructions to the given user.

  ## Examples

      iex> deliver_user_update_email_instructions(user, current_email, &url(~p"/users/settings/confirm-email/#{&1}"))
      {:ok, %{to: ..., body: ...}}

  """
  def deliver_user_update_email_instructions(%User{} = user, current_email, update_email_url_fun)
      when is_function(update_email_url_fun, 1) do
    {encoded_token, user_token} = UserToken.build_email_token(user, "change:#{current_email}")

    Repo.insert!(user_token)
    UserNotifier.deliver_update_email_instructions(user, update_email_url_fun.(encoded_token))
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for changing the user password.

  See `QuienEsMiAmigoInvisible.Accounts.User.password_changeset/3` for a list of supported options.

  ## Examples

      iex> change_user_password(user)
      %Ecto.Changeset{data: %User{}}

  """
  def change_user_password(user, attrs \\ %{}, opts \\ []) do
    User.password_changeset(user, attrs, opts)
  end

  @doc """
  Updates the user password.

  Returns a tuple with the updated user, as well as a list of expired tokens.

  ## Examples

      iex> update_user_password(user, %{password: ...})
      {:ok, {%User{}, [...]}}

      iex> update_user_password(user, %{password: "too short"})
      {:error, %Ecto.Changeset{}}

  """
  def update_user_password(user, attrs) do
    user
    |> User.password_changeset(attrs)
    |> update_user_and_delete_all_tokens()
  end

  ## Reset password

  @doc ~S"""
  Delivers the reset password instructions to the given user.

  ## Examples

      iex> deliver_user_reset_password_instructions(user, &url(~p"/users/reset-password/#{&1}"))
      {:ok, %{to: ..., body: ...}}

  """
  def deliver_user_reset_password_instructions(%User{} = user, reset_password_url_fun)
      when is_function(reset_password_url_fun, 1) do
    {encoded_token, user_token} = UserToken.build_email_token(user, "reset_password")

    Repo.insert!(user_token)
    UserNotifier.deliver_reset_password_instructions(user, reset_password_url_fun.(encoded_token))
  end

  @doc """
  Gets the user by reset password token.

  ## Examples

      iex> get_user_by_reset_password_token("validtoken")
      %User{}

      iex> get_user_by_reset_password_token("invalidtoken")
      nil

  """
  def get_user_by_reset_password_token(token) do
    with {:ok, query} <- UserToken.verify_reset_password_token_query(token),
         {%User{} = user, _token} <- Repo.one(query) do
      user
    else
      _ -> nil
    end
  end

  @doc """
  Resets the user password using the given token.

  If the token matches, the password is changed, every session token is
  revoked (all devices are logged out) and, if the account was still
  unconfirmed, receiving the reset email confirms it (the owner of the
  email proved control over it).

  La verificación del token y el update se ejecutan en una transacción
  con row lock del usuario, de forma que dos usos concurrentes del mismo
  token no puedan completarse y el token solo se consuma si la nueva
  contraseña es válida.

  ## Examples

      iex> reset_user_password(token, %{password: "new valid password"})
      {:ok, {%User{}, [...]}}

      iex> reset_user_password("badtoken", %{password: "new valid password"})
      {:error, :invalid_token}

  """
  def reset_user_password(token, attrs) do
    Repo.transact(fn ->
      with {:ok, query} <- UserToken.verify_reset_password_token_query(token),
           {%User{} = user, _token} <- Repo.one(query),
           # Row lock: serializa resets concurrentes sobre la misma cuenta
           %User{} = user <-
             Repo.one(from(u in User, where: u.id == ^user.id, lock: "FOR UPDATE")),
           # Re-verificación bajo el lock: si otro reset ya consumió el
           # token, este uso no es válido (uso único)
           {%User{}, _token} <- Repo.one(query) do
        user
        |> User.password_changeset(attrs)
        |> maybe_confirm_user()
        |> Repo.update()
        |> case do
          {:ok, user} ->
            tokens_to_expire = Repo.all_by(UserToken, user_id: user.id)

            Repo.delete_all(
              from(t in UserToken, where: t.id in ^Enum.map(tokens_to_expire, & &1.id))
            )

            {:ok, {user, tokens_to_expire}}

          {:error, %Changeset{} = changeset} ->
            {:error, changeset}
        end
      else
        _ -> {:error, :invalid_token}
      end
    end)
  end

  defp maybe_confirm_user(changeset) do
    case Changeset.get_field(changeset, :confirmed_at) do
      nil -> Changeset.change(changeset, confirmed_at: DateTime.utc_now(:second))
      _ -> changeset
    end
  end

  ## Session

  @doc """
  Generates a session token.
  """
  def generate_user_session_token(user) do
    {token, user_token} = UserToken.build_session_token(user)
    Repo.insert!(user_token)
    token
  end

  @doc """
  Gets the user with the given signed token.

  If the token is valid `{user, token_inserted_at}` is returned, otherwise `nil` is returned.
  """
  def get_user_by_session_token(token) do
    {:ok, query} = UserToken.verify_session_token_query(token)
    Repo.one(query)
  end

  @doc """
  Deletes the signed token with the given context.
  """
  def delete_user_session_token(token) do
    Repo.delete_all(from(UserToken, where: [token: ^token, context: "session"]))
    :ok
  end

  ## Token helper

  defp update_user_and_delete_all_tokens(changeset) do
    Repo.transact(fn ->
      with {:ok, user} <- Repo.update(changeset) do
        tokens_to_expire = Repo.all_by(UserToken, user_id: user.id)

        Repo.delete_all(from(t in UserToken, where: t.id in ^Enum.map(tokens_to_expire, & &1.id)))

        {:ok, {user, tokens_to_expire}}
      end
    end)
  end
end
