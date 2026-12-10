defmodule QuienEsMiAmigoInvisible.AccountsTest do
  use QuienEsMiAmigoInvisible.DataCase

  alias QuienEsMiAmigoInvisible.Accounts

  import QuienEsMiAmigoInvisible.AccountsFixtures
  alias QuienEsMiAmigoInvisible.Accounts.{User, UserToken}

  describe "get_user_by_email/1" do
    test "does not return the user if the email does not exist" do
      refute Accounts.get_user_by_email("unknown@example.com")
    end

    test "returns the user if the email exists" do
      %{id: id} = user = user_fixture()
      assert %User{id: ^id} = Accounts.get_user_by_email(user.email)
    end

    test "normalizes the email (case and surrounding spaces)" do
      user = user_fixture()

      assert %User{id: id} =
               Accounts.get_user_by_email("  #{String.upcase(user.email)} ")

      assert id == user.id
    end
  end

  describe "get_user_by_email_and_password/2" do
    test "does not return the user if the email does not exist" do
      refute Accounts.get_user_by_email_and_password("unknown@example.com", valid_user_password())
    end

    test "does not return the user if the password is not valid" do
      user = user_fixture()
      refute Accounts.get_user_by_email_and_password(user.email, "invalid password")
    end

    test "returns the user if the email and password are valid" do
      %{id: id} = user = user_fixture()

      assert %User{id: ^id} =
               Accounts.get_user_by_email_and_password(user.email, valid_user_password())
    end

    test "does not return an unconfirmed user" do
      user = unconfirmed_user_fixture()

      assert Accounts.get_user_by_email_and_password(user.email, valid_user_password()) ==
               {:error, :not_confirmed}
    end

    test "returns nil instead of erroring when the user has no password (Google-only)" do
      user = google_user_fixture()
      refute Accounts.get_user_by_email_and_password(user.email, "whatever password")
    end
  end

  describe "get_user!/1" do
    test "raises if id is invalid" do
      assert_raise Ecto.NoResultsError, fn ->
        Accounts.get_user!(-1)
      end
    end

    test "returns the user with the given id" do
      %{id: id} = user = user_fixture()
      assert %User{id: ^id} = Accounts.get_user!(user.id)
    end
  end

  describe "register_user/1" do
    test "requires email, name and password to be set" do
      {:error, changeset} = Accounts.register_user(%{})

      assert %{
               email: ["no puede estar vacío"],
               name: ["no puede estar vacío"],
               password: ["no puede estar vacía"]
             } = errors_on(changeset)
    end

    test "validates email when given" do
      {:error, changeset} =
        Accounts.register_user(
          valid_user_attributes(email: "not valid", password: valid_user_password())
        )

      assert %{email: ["no parece un email válido"]} = errors_on(changeset)
    end

    test "validates name when given" do
      {:error, changeset} =
        Accounts.register_user(valid_user_attributes(name: "x", password: valid_user_password()))

      assert %{name: ["debe tener entre 2 y 60 caracteres"]} = errors_on(changeset)

      {:error, changeset} =
        Accounts.register_user(
          valid_user_attributes(name: String.duplicate("a", 61), password: valid_user_password())
        )

      assert %{name: ["debe tener entre 2 y 60 caracteres"]} = errors_on(changeset)
    end

    test "validates maximum values for email for security" do
      too_long = String.duplicate("db", 100)

      {:error, changeset} =
        Accounts.register_user(
          valid_user_attributes(email: too_long, password: valid_user_password())
        )

      assert "es demasiado largo" in errors_on(changeset).email
    end

    test "validates password length" do
      {:error, changeset} =
        Accounts.register_user(valid_user_attributes(password: "corta1"))

      assert "debe tener entre 8 y 72 caracteres" in errors_on(changeset).password
    end

    test "accepts an 8-character password with a letter and a number" do
      assert {:ok, _user} = Accounts.register_user(valid_user_attributes(password: "abcdefg1"))
    end

    test "requires at least one letter and one number in the password" do
      {:error, changeset} = Accounts.register_user(valid_user_attributes(password: "12345678"))
      assert "debe incluir al menos una letra" in errors_on(changeset).password

      {:error, changeset} = Accounts.register_user(valid_user_attributes(password: "abcdefgh"))
      assert "debe incluir al menos un número" in errors_on(changeset).password
    end

    test "requires the password confirmation to match when it is sent" do
      {:error, changeset} =
        Accounts.register_user(
          valid_user_attributes(
            password: valid_user_password(),
            password_confirmation: "otra contraseña 9"
          )
        )

      assert "no coincide con la contraseña" in errors_on(changeset).password_confirmation
    end

    test "validates email uniqueness" do
      %{email: email} = user_fixture()

      {:error, changeset} =
        Accounts.register_user(
          valid_user_attributes(email: email, password: valid_user_password())
        )

      assert "ya tiene una cuenta asociada" in errors_on(changeset).email

      # Now try with the uppercased email too, to check that email case is ignored.
      {:error, changeset} =
        Accounts.register_user(
          valid_user_attributes(email: String.upcase(email), password: valid_user_password())
        )

      assert "ya tiene una cuenta asociada" in errors_on(changeset).email
    end

    test "normalizes email and name" do
      email = unique_user_email()

      {:ok, user} =
        Accounts.register_user(%{
          email: " #{String.upcase(email)} ",
          name: "  María   Paz  ",
          password: valid_user_password()
        })

      assert user.email == email
      assert user.name == "María Paz"
    end

    test "normalizes the name before validating its length" do
      email = unique_user_email()

      # "  a  " mide 5 antes de normalizar pero 1 después: debe rechazarse
      {:error, changeset} =
        Accounts.register_user(%{
          email: email,
          name: "  a  ",
          password: valid_user_password()
        })

      assert %{name: ["debe tener entre 2 y 60 caracteres"]} = errors_on(changeset)
      refute Accounts.get_user_by_email(email)

      # un nombre que solo contiene espacios tampoco debe colarse
      {:error, changeset} =
        Accounts.register_user(%{
          email: email,
          name: "   ",
          password: valid_user_password()
        })

      assert errors_on(changeset).name != []
      refute Accounts.get_user_by_email(email)
    end

    test "registers users with hashed password and unconfirmed" do
      email = unique_user_email()

      {:ok, user} =
        Accounts.register_user(
          valid_user_attributes(email: email, password: valid_user_password())
        )

      assert user.email == email
      assert is_binary(user.hashed_password)
      assert is_nil(user.confirmed_at)
      assert is_nil(user.password)
    end
  end

  describe "upsert_google_user/1" do
    test "creates a confirmed account without password" do
      email = unique_user_email()

      assert {:ok, %User{} = user} =
               Accounts.upsert_google_user(%{email: String.upcase(email), name: "  Ana  "})

      assert user.email == email
      assert user.name == "Ana"
      assert user.confirmed_at
      assert is_nil(user.hashed_password)
    end

    test "falls back to a generic name when Google gives no usable name" do
      # El email es privado (SPEC 2.2): nunca se deriva el nombre visible
      # de su local-part.
      assert {:ok, %User{} = user} = Accounts.upsert_google_user(%{email: unique_user_email()})
      assert user.name == "Participante"

      # nombre demasiado largo o solo espacios → mismo fallback
      assert {:ok, %User{} = long} =
               Accounts.upsert_google_user(%{
                 email: unique_user_email(),
                 name: String.duplicate("a", 61)
               })

      assert long.name == "Participante"

      assert {:ok, %User{} = blank} =
               Accounts.upsert_google_user(%{email: unique_user_email(), name: "   "})

      assert blank.name == "Participante"
    end

    test "links an existing password account by normalized email" do
      user = user_fixture()

      assert {:ok, %User{id: id}} =
               Accounts.upsert_google_user(%{
                 email: " #{String.upcase(user.email)} ",
                 name: "Otro"
               })

      assert id == user.id
    end

    test "prevents takeover of a pre-registered unconfirmed account" do
      # Alguien pre-registra el email de la víctima sin confirmarlo nunca:
      # ni la contraseña ni los tokens de ese registro demostraron la
      # propiedad del email. Cuando Google la verifica, se confirma la
      # cuenta descartando esa contraseña y revocando los tokens previos.
      victim = unconfirmed_user_fixture()
      {:ok, _} = Accounts.deliver_user_confirmation_instructions(victim, & &1)
      _stale_session = Accounts.generate_user_session_token(victim)

      assert {:ok, %User{} = updated} =
               Accounts.upsert_google_user(%{
                 email: String.upcase(victim.email),
                 name: victim.name
               })

      assert updated.id == victim.id
      assert updated.confirmed_at
      assert is_nil(updated.hashed_password)
      refute Repo.get_by(UserToken, user_id: victim.id)

      # la contraseña elegida en el pre-registro ya no sirve
      refute Accounts.get_user_by_email_and_password(victim.email, valid_user_password())
    end

    test "keeps the password and sessions of an already confirmed account" do
      user = user_fixture()
      session_token = Accounts.generate_user_session_token(user)

      assert {:ok, %User{} = updated} =
               Accounts.upsert_google_user(%{email: user.email, name: "Otro"})

      assert updated.id == user.id

      # el propietario ya demostró el email al confirmar: se conserva todo
      assert Accounts.get_user_by_email_and_password(user.email, valid_user_password())
      assert Accounts.get_user_by_session_token(session_token)
    end

    test "resolves concurrent upserts into a single linked account" do
      email = unique_user_email()
      parent = self()

      tasks =
        for i <- 1..3 do
          Task.async(fn ->
            send(parent, {:ready, self()})
            receive do: (:go -> :ok)
            Accounts.upsert_google_user(%{email: email, name: "Corredor #{i}"})
          end)
        end

      for _ <- tasks do
        assert_receive {:ready, _pid}, 1_000
      end

      for task <- tasks, do: send(task.pid, :go)

      results = Enum.map(tasks, &Task.await(&1, 5_000))

      assert Enum.all?(results, &match?({:ok, %User{}}, &1))

      users = Repo.all(from(u in User, where: u.email == ^email))
      assert [%User{} = only] = users
      assert only.confirmed_at
    end
  end

  describe "update_user_profile/2" do
    test "updates the visible name" do
      user = user_fixture()
      assert {:ok, %User{} = user} = Accounts.update_user_profile(user, %{name: "Nuevo Nombre"})
      assert user.name == "Nuevo Nombre"
    end

    test "validates the name" do
      user = user_fixture()
      assert {:error, changeset} = Accounts.update_user_profile(user, %{name: "x"})
      assert %{name: ["debe tener entre 2 y 60 caracteres"]} = errors_on(changeset)
    end
  end

  describe "deliver_user_confirmation_instructions/2" do
    setup do
      %{user: unconfirmed_user_fixture()}
    end

    test "sends token through notification", %{user: user} do
      token =
        extract_user_token(fn url ->
          Accounts.deliver_user_confirmation_instructions(user, url)
        end)

      {:ok, token} = Base.url_decode64(token, padding: false)
      assert user_token = Repo.get_by(UserToken, token: :crypto.hash(:sha256, token))
      assert user_token.user_id == user.id
      assert user_token.sent_to == user.email
      assert user_token.context == "confirm"
    end
  end

  describe "confirm_user/1" do
    setup do
      user = unconfirmed_user_fixture()

      token =
        extract_user_token(fn url ->
          Accounts.deliver_user_confirmation_instructions(user, url)
        end)

      %{user: user, token: token}
    end

    test "confirms the user with a valid token", %{user: user, token: token} do
      assert {:ok, confirmed_user} = Accounts.confirm_user(token)
      assert confirmed_user.confirmed_at
      assert confirmed_user.id == user.id

      # pending confirmation tokens are removed
      refute Repo.get_by(UserToken, user_id: user.id, context: "confirm")
    end

    test "confirms only once", %{user: user, token: token} do
      assert {:ok, _} = Accounts.confirm_user(token)

      # the token was deleted, so a second use is invalid
      assert {:error, :invalid_token} = Accounts.confirm_user(token)
      assert Repo.get!(User, user.id).confirmed_at
    end

    test "does not confirm with an invalid token" do
      assert {:error, :invalid_token} = Accounts.confirm_user("oops")
    end

    test "does not confirm with an expired token", %{user: user, token: token} do
      {1, nil} = Repo.update_all(UserToken, set: [inserted_at: ~N[2020-01-01 00:00:00]])

      assert {:error, :invalid_token} = Accounts.confirm_user(token)
      refute Repo.get!(User, user.id).confirmed_at
    end
  end

  describe "sudo_mode?/2" do
    test "validates the authenticated_at time" do
      now = DateTime.utc_now()

      assert Accounts.sudo_mode?(%User{authenticated_at: DateTime.utc_now()})
      assert Accounts.sudo_mode?(%User{authenticated_at: DateTime.add(now, -19, :minute)})
      refute Accounts.sudo_mode?(%User{authenticated_at: DateTime.add(now, -21, :minute)})

      # minute override
      refute Accounts.sudo_mode?(
               %User{authenticated_at: DateTime.add(now, -11, :minute)},
               -10
             )

      # not authenticated
      refute Accounts.sudo_mode?(%User{})
    end
  end

  describe "change_user_email/3" do
    test "returns a user changeset" do
      assert %Ecto.Changeset{} = changeset = Accounts.change_user_email(%User{})
      assert changeset.required == [:email]
    end
  end

  describe "deliver_user_update_email_instructions/3" do
    setup do
      %{user: user_fixture()}
    end

    test "sends token through notification", %{user: user} do
      token =
        extract_user_token(fn url ->
          Accounts.deliver_user_update_email_instructions(user, "current@example.com", url)
        end)

      {:ok, token} = Base.url_decode64(token, padding: false)
      assert user_token = Repo.get_by(UserToken, token: :crypto.hash(:sha256, token))
      assert user_token.user_id == user.id
      assert user_token.sent_to == user.email
      assert user_token.context == "change:current@example.com"
    end
  end

  describe "update_user_email/2" do
    setup do
      user = user_fixture()
      email = unique_user_email()

      token =
        extract_user_token(fn url ->
          Accounts.deliver_user_update_email_instructions(%{user | email: email}, user.email, url)
        end)

      %{user: user, token: token, email: email}
    end

    test "updates the email with a valid token", %{user: user, token: token, email: email} do
      assert {:ok, %{email: ^email}} = Accounts.update_user_email(user, token)
      changed_user = Repo.get!(User, user.id)
      assert changed_user.email != user.email
      assert changed_user.email == email
      refute Repo.get_by(UserToken, user_id: user.id)
    end

    test "does not update email with invalid token", %{user: user} do
      assert Accounts.update_user_email(user, "oops") ==
               {:error, :transaction_aborted}

      assert Repo.get!(User, user.id).email == user.email
      assert Repo.get_by(UserToken, user_id: user.id)
    end

    test "does not update email if user email changed", %{user: user, token: token} do
      assert Accounts.update_user_email(%{user | email: "current@example.com"}, token) ==
               {:error, :transaction_aborted}

      assert Repo.get!(User, user.id).email == user.email
      assert Repo.get_by(UserToken, user_id: user.id)
    end

    test "does not update email if token expired", %{user: user, token: token} do
      {1, nil} = Repo.update_all(UserToken, set: [inserted_at: ~N[2020-01-01 00:00:00]])

      assert Accounts.update_user_email(user, token) ==
               {:error, :transaction_aborted}

      assert Repo.get!(User, user.id).email == user.email
      assert Repo.get_by(UserToken, user_id: user.id)
    end
  end

  describe "change_user_password/3" do
    test "returns a user changeset" do
      assert %Ecto.Changeset{} = changeset = Accounts.change_user_password(%User{})
      assert changeset.required == [:password]
    end

    test "allows fields to be set" do
      changeset =
        Accounts.change_user_password(
          %User{},
          %{
            "password" => "new valid password 1"
          },
          hash_password: false
        )

      assert changeset.valid?
      assert get_change(changeset, :password) == "new valid password 1"
      assert is_nil(get_change(changeset, :hashed_password))
    end
  end

  describe "update_user_password/2" do
    setup do
      %{user: user_fixture()}
    end

    test "validates password", %{user: user} do
      {:error, changeset} =
        Accounts.update_user_password(user, %{
          password: "corta1",
          password_confirmation: "another"
        })

      assert %{
               password: ["debe tener entre 8 y 72 caracteres"],
               password_confirmation: ["no coincide con la contraseña"]
             } = errors_on(changeset)
    end

    test "validates maximum values for password for security", %{user: user} do
      too_long = String.duplicate("db", 100)

      {:error, changeset} =
        Accounts.update_user_password(user, %{password: too_long})

      assert "debe tener entre 8 y 72 caracteres" in errors_on(changeset).password
    end

    test "updates the password", %{user: user} do
      {:ok, {user, expired_tokens}} =
        Accounts.update_user_password(user, %{
          password: "new valid password 1"
        })

      assert expired_tokens == []
      assert is_nil(user.password)
      assert Accounts.get_user_by_email_and_password(user.email, "new valid password 1")
    end

    test "allows Google-only users to set a password", %{user: _} do
      user = google_user_fixture()

      {:ok, {user, _}} = Accounts.update_user_password(user, %{password: "new valid password 1"})
      assert Accounts.get_user_by_email_and_password(user.email, "new valid password 1")
    end

    test "deletes all tokens for the given user", %{user: user} do
      _ = Accounts.generate_user_session_token(user)

      {:ok, {_, _}} =
        Accounts.update_user_password(user, %{
          password: "new valid password 1"
        })

      refute Repo.get_by(UserToken, user_id: user.id)
    end
  end

  describe "deliver_user_reset_password_instructions/2" do
    setup do
      %{user: user_fixture()}
    end

    test "sends token through notification", %{user: user} do
      token =
        extract_user_token(fn url ->
          Accounts.deliver_user_reset_password_instructions(user, url)
        end)

      {:ok, token} = Base.url_decode64(token, padding: false)
      assert user_token = Repo.get_by(UserToken, token: :crypto.hash(:sha256, token))
      assert user_token.user_id == user.id
      assert user_token.sent_to == user.email
      assert user_token.context == "reset_password"
    end
  end

  describe "get_user_by_reset_password_token/1" do
    setup do
      user = user_fixture()

      token =
        extract_user_token(fn url ->
          Accounts.deliver_user_reset_password_instructions(user, url)
        end)

      %{user: user, token: token}
    end

    test "returns user by token", %{user: user, token: token} do
      assert %User{id: user_id} = Accounts.get_user_by_reset_password_token(token)
      assert user_id == user.id
    end

    test "does not return user for invalid token" do
      refute Accounts.get_user_by_reset_password_token("oops")
    end

    test "does not return user for expired token", %{token: token} do
      {1, nil} = Repo.update_all(UserToken, set: [inserted_at: ~N[2020-01-01 00:00:00]])
      refute Accounts.get_user_by_reset_password_token(token)
    end
  end

  describe "reset_user_password/2" do
    setup do
      user = user_fixture()

      token =
        extract_user_token(fn url ->
          Accounts.deliver_user_reset_password_instructions(user, url)
        end)

      %{user: user, token: token}
    end

    test "resets the password with a valid token", %{user: user, token: token} do
      assert {:ok, {updated_user, _expired_tokens}} =
               Accounts.reset_user_password(token, %{password: "new valid password 1"})

      assert updated_user.id == user.id
      assert Accounts.get_user_by_email_and_password(user.email, "new valid password 1")
      refute Accounts.get_user_by_email_and_password(user.email, valid_user_password())
    end

    test "expires all sessions after a reset", %{user: user, token: token} do
      session_token = Accounts.generate_user_session_token(user)

      assert {:ok, {_user, expired_tokens}} =
               Accounts.reset_user_password(token, %{password: "new valid password 1"})

      assert %UserToken{token: ^session_token} =
               Enum.find(expired_tokens, &(&1.token == session_token))

      refute Accounts.get_user_by_session_token(session_token)
      refute Repo.get_by(UserToken, user_id: user.id)
    end

    test "confirms the account when resetting from an unconfirmed state" do
      user = unconfirmed_user_fixture()

      token =
        extract_user_token(fn url ->
          Accounts.deliver_user_reset_password_instructions(user, url)
        end)

      assert {:ok, {updated_user, _}} =
               Accounts.reset_user_password(token, %{password: "new valid password 1"})

      assert updated_user.confirmed_at
    end

    test "does not reset with an invalid token" do
      assert {:error, :invalid_token} =
               Accounts.reset_user_password("oops", %{password: "new valid password 1"})
    end

    test "does not reset with an expired token", %{user: user, token: token} do
      {1, nil} = Repo.update_all(UserToken, set: [inserted_at: ~N[2020-01-01 00:00:00]])

      assert {:error, :invalid_token} =
               Accounts.reset_user_password(token, %{password: "new valid password 1"})

      assert Accounts.get_user_by_email_and_password(user.email, valid_user_password())
    end

    test "validates the new password", %{token: token} do
      assert {:error, %Ecto.Changeset{}} =
               Accounts.reset_user_password(token, %{password: "short"})
    end

    test "does not consume the token when the new password is invalid", %{
      user: user,
      token: token
    } do
      assert {:error, %Ecto.Changeset{}} =
               Accounts.reset_user_password(token, %{password: "short"})

      # el token sigue vivo: se puede reintentar con una contraseña válida
      assert {:ok, {updated, _}} =
               Accounts.reset_user_password(token, %{password: "new valid password 1"})

      assert updated.id == user.id
      assert Accounts.get_user_by_email_and_password(user.email, "new valid password 1")
    end

    test "allows a single successful use of the reset token", %{user: user, token: token} do
      assert {:ok, {_user, _expired}} =
               Accounts.reset_user_password(token, %{password: "new valid password 1"})

      assert {:error, :invalid_token} =
               Accounts.reset_user_password(token, %{password: "another valid password 2"})

      # sigue vigente la primera contraseña, no la del segundo intento
      assert Accounts.get_user_by_email_and_password(user.email, "new valid password 1")
    end
  end

  describe "generate_user_session_token/1" do
    setup do
      %{user: user_fixture()}
    end

    test "generates a token", %{user: user} do
      token = Accounts.generate_user_session_token(user)
      assert user_token = Repo.get_by(UserToken, token: token)
      assert user_token.context == "session"
      assert user_token.authenticated_at != nil

      # Creating the same token for another user should fail
      assert_raise Ecto.ConstraintError, fn ->
        Repo.insert!(%UserToken{
          token: user_token.token,
          user_id: user_fixture().id,
          context: "session"
        })
      end
    end

    test "duplicates the authenticated_at of given user in new token", %{user: user} do
      user = %{user | authenticated_at: DateTime.add(DateTime.utc_now(:second), -3600)}
      token = Accounts.generate_user_session_token(user)
      assert user_token = Repo.get_by(UserToken, token: token)
      assert user_token.authenticated_at == user.authenticated_at
      assert DateTime.compare(user_token.inserted_at, user.authenticated_at) == :gt
    end
  end

  describe "get_user_by_session_token/1" do
    setup do
      user = user_fixture()
      token = Accounts.generate_user_session_token(user)
      %{user: user, token: token}
    end

    test "returns user by token", %{user: user, token: token} do
      assert {session_user, token_inserted_at} = Accounts.get_user_by_session_token(token)
      assert session_user.id == user.id
      assert session_user.authenticated_at != nil
      assert token_inserted_at != nil
    end

    test "does not return user for invalid token" do
      refute Accounts.get_user_by_session_token("oops")
    end

    test "does not return user for expired token", %{token: token} do
      dt = ~N[2020-01-01 00:00:00]
      {1, nil} = Repo.update_all(UserToken, set: [inserted_at: dt, authenticated_at: dt])
      refute Accounts.get_user_by_session_token(token)
    end
  end

  describe "delete_user_session_token/1" do
    test "deletes the token" do
      user = user_fixture()
      token = Accounts.generate_user_session_token(user)
      assert Accounts.delete_user_session_token(token) == :ok
      refute Accounts.get_user_by_session_token(token)
    end
  end

  describe "inspect/2 for the User module" do
    test "does not include password" do
      refute inspect(%User{password: "123456"}) =~ "password: \"123456\""
    end
  end
end
