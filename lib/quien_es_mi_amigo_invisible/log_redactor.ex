defmodule QuienEsMiAmigoInvisible.LogRedactor do
  @moduledoc """
  Filtro primario de `:logger` que tapa contraseñas en todo lo que se loguea.

  Phoenix ya filtra los parámetros de las peticiones HTTP, pero no los
  informes de caída: si una LiveView revienta, Elixir escribe su último
  mensaje (el formulario tal cual, con `user[password]=...`) y a veces el
  estado o los argumentos de la función que falló. Ninguna contraseña debe
  llegar a los logs, ni siquiera en un error.

  Actúa sobre cualquier clave que contenga "password" (`password`,
  `password_confirmation`, `current_password`...):

    * en texto: formularios codificados (`user%5Bpassword%5D=...`), mapas
      inspeccionados (`"password" => "..."`), JSON (`"password":"..."`) y
      keywords/structs (`password: "..."`);
    * en términos (informes sin traducir y metadatos como `crash_reason`):
      valores de mapas con esas claves y cadenas con los formatos de arriba.

  El traductor de Elixir corre antes (convierte los informes OTP en texto),
  así que casi siempre se trabaja sobre el texto ya formateado.
  """

  @filtered "[FILTERED]"

  # Cadena entre comillas con escapes; la comilla final es opcional porque
  # el inspect puede truncar el valor a mitad.
  @quoted ~S/"(?:[^"\\]|\\.)*"?/

  # {patrón, sustitución}. En una función: desde OTP 28 las regex
  # compiladas no pueden vivir en atributos de módulo.
  defp patterns do
    [
      # user%5Bpassword%5D=secreto&... / password=secreto
      {~r/([^\s=&"?]*password[^\s=&"]*=)[^\s&"]*/i, "\\1#{@filtered}"},
      # "password" => "secreto" / "password":"secreto"
      {Regex.compile!(~S/("[^"\s]*password[^"\s]*"\s*(?:=>|:)\s*)/ <> @quoted, "i"),
       "\\1\"#{@filtered}\""},
      # password: "secreto" (keywords, structs, átomos)
      {Regex.compile!(~S/(\b\w*password\w*:\s+)/ <> @quoted, "i"), "\\1\"#{@filtered}\""}
    ]
  end

  @doc "Instala el filtro (idempotente)."
  def install do
    case :logger.add_primary_filter(__MODULE__, {&__MODULE__.filter/2, []}) do
      :ok -> :ok
      {:error, {:already_exist, _}} -> :ok
    end
  end

  @doc false
  def filter(%{msg: msg, meta: meta} = event, _opts) do
    %{event | msg: redact_msg(msg), meta: redact(meta)}
  end

  defp redact_msg({:string, chardata}), do: {:string, redact_chardata(chardata)}
  defp redact_msg({:report, report}), do: {:report, redact(report)}
  defp redact_msg({format, args}) when is_list(args), do: {format, redact(args)}
  defp redact_msg(other), do: other

  defp redact_chardata(chardata) do
    chardata |> IO.chardata_to_string() |> redact_string()
  rescue
    # Chardata no convertible (bytes sueltos): se deja como binario crudo.
    _ -> chardata |> IO.iodata_to_binary() |> redact_string()
  end

  @doc false
  def redact_string(string) when is_binary(string) do
    if String.contains?(String.downcase(string), "password") do
      Enum.reduce(patterns(), string, fn {regex, replacement}, acc ->
        Regex.replace(regex, acc, replacement)
      end)
    else
      string
    end
  end

  @doc false
  def redact(%{__struct__: _} = struct) do
    struct |> Map.from_struct() |> redact_map() |> then(&struct(struct.__struct__, &1))
  rescue
    # Structs con claves forzadas o sin constructor: se recorren como mapa.
    _ -> struct
  end

  def redact(map) when is_map(map), do: redact_map(map)
  def redact(binary) when is_binary(binary), do: redact_string(binary)

  def redact(tuple) when is_tuple(tuple),
    do: tuple |> Tuple.to_list() |> redact_list() |> List.to_tuple()

  def redact(list) when is_list(list), do: redact_list(list)
  def redact(other), do: other

  defp redact_map(map) do
    Map.new(map, fn {key, value} ->
      if password_key?(key), do: {key, @filtered}, else: {key, redact(value)}
    end)
  end

  # Admite listas impropias (iodata tipo [a | "b"]).
  defp redact_list([]), do: []
  defp redact_list([head | tail]), do: [redact(head) | redact_list(tail)]
  defp redact_list(tail), do: redact(tail)

  defp password_key?(key) when is_atom(key), do: password_key?(Atom.to_string(key))

  defp password_key?(key) when is_binary(key),
    do: String.contains?(String.downcase(key), "password")

  defp password_key?(_key), do: false
end
