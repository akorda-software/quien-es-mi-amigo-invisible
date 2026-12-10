defmodule QuienEsMiAmigoInvisible.FailingMailerAdapter do
  @moduledoc """
  Adapter de Swoosh para tests que simula un proveedor de correo roto.

  `mode: :error` devuelve `{:error, ...}` como un SMTP que rechaza el envío
  (p. ej. SES sin permiso); `mode: :raise` lanza como gen_smtp con una
  cabecera mal formada. Se activa cambiando la config del Mailer, así que
  los tests que lo usan no pueden ser `async`.
  """

  use Swoosh.Adapter

  def deliver(_email, config) do
    case config[:mode] do
      :raise -> raise "smtp explotó"
      _error -> {:error, {:send, {:permanent_failure, ~c"smtp.test", "554 Access denied"}}}
    end
  end
end
