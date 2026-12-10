defmodule QuienEsMiAmigoInvisible.Repo.Migrations.EncryptMessagesAndWishlists do
  @moduledoc """
  Cifra en reposo los mensajes de chat (`messages.body`) y las wishlists
  (`memberships.wishlist`): la columna pasa de `text` a `bytea` con el
  formato de `QuienEsMiAmigoInvisible.Vault`. Los valores existentes se
  cifran aquí, por lotes, con la clave configurada (en producción,
  `MESSAGE_ENCRYPTION_KEY`, que debe existir antes de desplegar).

  `down` los descifra de vuelta a texto (hace falta la misma clave).
  """

  use Ecto.Migration

  alias QuienEsMiAmigoInvisible.Vault

  @batch 500

  def up do
    encrypt_column(:messages, :body, null: false)
    encrypt_column(:memberships, :wishlist, null: true)
  end

  def down do
    decrypt_column(:messages, :body, null: false)
    decrypt_column(:memberships, :wishlist, null: true)
  end

  defp encrypt_column(table, column, null: null?) do
    tmp = :"#{column}_encrypted"

    alter table(table) do
      add tmp, :binary
    end

    flush()
    convert(table, column, tmp, &Vault.encrypt/1)
    swap(table, column, tmp, null?)
  end

  defp decrypt_column(table, column, null: null?) do
    tmp = :"#{column}_plain"

    alter table(table) do
      add tmp, :text
    end

    flush()

    convert(table, column, tmp, fn ciphertext ->
      {:ok, plaintext} = Vault.decrypt(ciphertext)
      plaintext
    end)

    swap(table, column, tmp, null?)
  end

  # Copia `from` → `to` transformando cada valor, por lotes de @batch filas
  # (solo las que tienen valor y aún no se han copiado).
  defp convert(table, from, to, fun) do
    %{rows: rows} =
      repo().query!(
        "SELECT id, #{from} FROM #{table} WHERE #{from} IS NOT NULL AND #{to} IS NULL LIMIT #{@batch}"
      )

    if rows != [] do
      {ids, values} = rows |> Enum.map(fn [id, value] -> {id, fun.(value)} end) |> Enum.unzip()

      value_type =
        if to |> Atom.to_string() |> String.ends_with?("_plain"), do: "text", else: "bytea"

      repo().query!(
        """
        UPDATE #{table} AS t SET #{to} = v.value
        FROM unnest($1::uuid[], $2::#{value_type}[]) AS v(id, value)
        WHERE t.id = v.id
        """,
        [ids, values]
      )

      convert(table, from, to, fun)
    end
  end

  defp swap(table, column, tmp, null?) do
    alter table(table) do
      remove column
    end

    rename table(table), tmp, to: column

    if not null? do
      execute "ALTER TABLE #{table} ALTER COLUMN #{column} SET NOT NULL"
    end
  end
end
