defmodule QuienEsMiAmigoInvisible.Groups.Tx do
  @moduledoc false
  # Transacciones del dominio con bloqueo de la fila del grupo, compartidas
  # por `Groups` y sus submódulos (`Groups.Chat`, `Groups.Inbox`).

  import Ecto.Query

  alias QuienEsMiAmigoInvisible.Groups.Events
  alias QuienEsMiAmigoInvisible.Groups.Group
  alias QuienEsMiAmigoInvisible.Repo

  @doc """
  Ejecuta `fun.(group)` en una transacción con la fila del grupo
  bloqueada y emite sus eventos tras el commit (`Groups.Events.emit/2`).

  Por defecto `FOR UPDATE`: las mutaciones del mismo grupo quedan
  serializadas. `lock: "FOR SHARE"` para operaciones que solo necesitan
  que el grupo no cambie mientras tanto (enviar un mensaje): varias pueden
  correr a la vez, pero esperan a cualquier mutación y la mutación a ellas.

  `fun` devuelve `{:ok, value}`, `{:ok, value, events}` o `{:error, reason}`
  (o llama a `Repo.rollback/1`).
  """
  def with_group_lock(group_id, fun, opts \\ []) when is_function(fun, 1) do
    lock = Keyword.get(opts, :lock, "FOR UPDATE")

    with {:ok, group_id} <- cast_uuid(group_id) do
      Repo.transaction(fn ->
        case Repo.one(locked_group(group_id, lock)) do
          nil -> Repo.rollback(:not_found)
          group -> fun.(group)
        end
      end)
      |> flatten_transaction()
      |> Events.emit(group_id)
    end
  end

  # Ecto solo admite locks literales.
  defp locked_group(group_id, "FOR UPDATE"),
    do: from(g in Group, where: g.id == ^group_id, lock: "FOR UPDATE")

  defp locked_group(group_id, "FOR SHARE"),
    do: from(g in Group, where: g.id == ^group_id, lock: "FOR SHARE")

  defp flatten_transaction({:ok, {:ok, value}}), do: {:ok, value}
  defp flatten_transaction({:ok, {:ok, value, events}}), do: {:ok, value, events}
  defp flatten_transaction({:ok, {:error, reason}}), do: {:error, reason}
  defp flatten_transaction({:error, reason}), do: {:error, reason}

  @doc "UUID canónico o `{:error, :invalid_id}` (IDs que llegan de la URL)."
  def cast_uuid(value) when is_binary(value) do
    case Ecto.UUID.cast(value) do
      {:ok, uuid} -> {:ok, uuid}
      :error -> {:error, :invalid_id}
    end
  end

  def cast_uuid(_other), do: {:error, :invalid_id}
end
