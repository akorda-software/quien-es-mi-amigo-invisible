defmodule QuienEsMiAmigoInvisible.Encrypted.Text do
  @moduledoc """
  Tipo Ecto para texto cifrado en reposo (`QuienEsMiAmigoInvisible.Vault`).
  Columna `bytea`; en el código es un string normal: se cifra al guardar
  y se descifra al leer. Las validaciones (longitud, obligatorio) actúan
  sobre el texto, antes de cifrar.

  No sirve para buscar, ordenar ni comparar en SQL (cada valor lleva un
  IV aleatorio): solo para textos que se leen tal cual.
  """

  use Ecto.Type

  alias QuienEsMiAmigoInvisible.Vault

  @impl true
  def type, do: :binary

  @impl true
  def cast(value) when is_binary(value), do: {:ok, value}
  def cast(_value), do: :error

  @impl true
  def dump(value) when is_binary(value), do: {:ok, Vault.encrypt(value)}
  def dump(_value), do: :error

  @impl true
  def load(value) when is_binary(value), do: Vault.decrypt(value)
  def load(_value), do: :error

  # El valor guardado cambia en cada escritura (IV nuevo): comparar el
  # texto evita escribir si no ha cambiado.
  @impl true
  def equal?(a, b), do: a == b
end
