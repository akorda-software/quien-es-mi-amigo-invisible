defmodule QuienEsMiAmigoInvisible.AccountsFixtures do
  @moduledoc """
  This module defines test helpers for creating
  entities via the `QuienEsMiAmigoInvisible.Accounts` context.
  """

  import Ecto.Query

  alias QuienEsMiAmigoInvisible.Accounts
  alias QuienEsMiAmigoInvisible.Accounts.Scope

  def unique_user_email, do: "user#{System.unique_integer()}@example.com"
  def valid_user_password, do: "hola mundo secreto 1!"

  def valid_user_attributes(attrs \\ %{}) do
    Enum.into(attrs, %{
      email: unique_user_email(),
      name: "Usuario #{System.unique_integer([:positive])}"
    })
  end

  @doc """
  Registra un usuario con email + contraseña, sin confirmar.
  """
  def unconfirmed_user_fixture(attrs \\ %{}) do
    attrs =
      attrs
      |> valid_user_attributes()
      |> Map.put_new(:password, valid_user_password())

    {:ok, user} = Accounts.register_user(attrs)

    user
  end

  @doc """
  Registra y confirma un usuario (email + contraseña).
  """
  def user_fixture(attrs \\ %{}) do
    user = unconfirmed_user_fixture(attrs)

    token =
      extract_user_token(fn url ->
        Accounts.deliver_user_confirmation_instructions(user, url)
      end)

    {:ok, user} = Accounts.confirm_user(token)

    user
  end

  @doc """
  Crea o vincula una cuenta mediante una identidad verificada de Google.
  """
  def google_user_fixture(attrs \\ %{}) do
    attrs =
      Enum.into(attrs, %{
        email: unique_user_email(),
        name: "Gugel #{System.unique_integer([:positive])}"
      })

    {:ok, user} = Accounts.upsert_google_user(attrs)

    user
  end

  def user_scope_fixture do
    user = user_fixture()
    user_scope_fixture(user)
  end

  def user_scope_fixture(user) do
    Scope.for_user(user)
  end

  def extract_user_token(fun) do
    {:ok, captured_email} = fun.(&"[TOKEN]#{&1}[TOKEN]")
    [_, token | _] = String.split(captured_email.text_body, "[TOKEN]")
    token
  end

  def override_token_authenticated_at(token, authenticated_at) when is_binary(token) do
    QuienEsMiAmigoInvisible.Repo.update_all(
      from(t in Accounts.UserToken,
        where: t.token == ^token
      ),
      set: [authenticated_at: authenticated_at]
    )
  end

  def offset_user_token(token, amount_to_add, unit) do
    dt = DateTime.add(DateTime.utc_now(:second), amount_to_add, unit)

    QuienEsMiAmigoInvisible.Repo.update_all(
      from(ut in Accounts.UserToken, where: ut.token == ^token),
      set: [inserted_at: dt, authenticated_at: dt]
    )
  end
end
