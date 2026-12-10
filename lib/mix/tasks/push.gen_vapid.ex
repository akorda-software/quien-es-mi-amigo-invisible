defmodule Mix.Tasks.Push.GenVapid do
  @shortdoc "Genera un par de claves VAPID para Web Push"

  @moduledoc """
  Genera un par de claves VAPID (P-256, base64url) para las
  notificaciones del navegador:

      mix push.gen_vapid

  Pon la salida como variables de entorno en producción
  (`VAPID_PUBLIC_KEY` y `VAPID_PRIVATE_KEY`). Genéralas una sola vez:
  cambiarlas invalida las suscripciones que ya existan.
  """

  use Mix.Task

  @impl true
  def run(_args) do
    keys = QuienEsMiAmigoInvisible.Push.WebPush.generate_vapid_keys()

    Mix.shell().info("""
    VAPID_PUBLIC_KEY=#{keys.public_key}
    VAPID_PRIVATE_KEY=#{keys.private_key}
    """)
  end
end
