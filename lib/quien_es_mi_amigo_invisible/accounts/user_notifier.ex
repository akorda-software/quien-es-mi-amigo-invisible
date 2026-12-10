defmodule QuienEsMiAmigoInvisible.Accounts.UserNotifier do
  @moduledoc """
  Emails de cuenta (confirmación, contraseña, cambio de email) con la
  plantilla común `QuienEsMiAmigoInvisible.Mail`.

  Cada email sale en el idioma preferido del usuario
  (`user.preferred_locale`, fijado al registrarse según el dominio de
  entrada): se fija el locale del proceso durante la composición y se
  restaura después.
  """

  import Swoosh.Email

  require Logger

  use Gettext, backend: QuienEsMiAmigoInvisibleWeb.Gettext

  alias QuienEsMiAmigoInvisible.{Mail, Mailer}

  @backend QuienEsMiAmigoInvisibleWeb.Gettext

  defp deliver(recipient, locale, content) do
    email =
      new()
      |> to(recipient)
      |> from(Mail.from(locale))
      |> Mail.compose(Map.put(content, :locale, locale))

    with_locale(locale, fn ->
      case safe_deliver(email) do
        {:ok, _metadata} ->
          {:ok, email}

        {:error, reason} ->
          Logger.warning("email de cuenta no enviado (#{content.subject}): #{inspect(reason)}")
          {:error, reason}
      end
    end)
  end

  # Un fallo del proveedor (SES sin permiso, remitente mal configurado…)
  # nunca debe tumbar la pantalla que envía: gen_smtp a veces lanza en vez
  # de devolver error. Quien llama decide qué contar al usuario.
  defp safe_deliver(email) do
    Mailer.deliver(email)
  rescue
    exception -> {:error, {:exception, Exception.message(exception)}}
  end

  # La composición (subject/párrafos ya traducidos antes de llegar aquí
  # via gettext) ocurre en el proceso llamante: se fija su locale antes
  # de construir el contenido y se restaura al salir.
  defp with_locale(locale, fun) do
    previous = Gettext.get_locale(@backend)
    Gettext.put_locale(@backend, locale)

    try do
      fun.()
    after
      Gettext.put_locale(@backend, previous)
    end
  end

  @doc """
  Deliver instructions to confirm a new account.
  """
  def deliver_confirmation_instructions(user, url) do
    locale = user.preferred_locale || "es"

    with_locale(locale, fn ->
      deliver(user.email, locale, %{
        subject: gettext("Confirma tu cuenta"),
        preheader: gettext("Un clic y ya puedes montar (o unirte a) tu sorteo."),
        headline: gettext("Un paso y dentro."),
        paragraphs: [
          gettext("Hola %{name}:", name: user.name),
          gettext(
            "Bienvenido a Quién es mi amigo invisible. Confirma tu cuenta para poder entrar, crear grupos y aceptar invitaciones."
          )
        ],
        cta: {gettext("Confirmar mi cuenta"), url},
        notes: [gettext("Si no creaste esta cuenta, ignora este correo.")]
      })
    end)
  end

  @doc """
  Deliver instructions to reset a user password.
  """
  def deliver_reset_password_instructions(user, url) do
    locale = user.preferred_locale || "es"

    with_locale(locale, fn ->
      deliver(user.email, locale, %{
        subject: gettext("Restablece tu contraseña"),
        preheader: gettext("Elige una contraseña nueva para tu cuenta."),
        headline: gettext("Nueva y secreta."),
        paragraphs: [
          gettext("Hola %{name}:", name: user.name),
          gettext("Has pedido restablecer tu contraseña. Elige una nueva en el enlace de abajo.")
        ],
        cta: {gettext("Elegir contraseña nueva"), url},
        notes: [gettext("Si no fuiste tú, ignora este correo: tu contraseña no cambiará.")]
      })
    end)
  end

  @doc """
  Deliver instructions to update a user email.
  """
  def deliver_update_email_instructions(user, url) do
    locale = user.preferred_locale || "es"

    with_locale(locale, fn ->
      deliver(user.email, locale, %{
        subject: gettext("Confirma tu nuevo email"),
        preheader: gettext("Confirma el cambio para empezar a usar esta dirección."),
        headline: gettext("Confirma tu nuevo email."),
        paragraphs: [
          gettext("Hola:"),
          gettext(
            "Has pedido usar esta dirección en tu cuenta. Confírmalo y a partir de ahora te escribiremos aquí."
          )
        ],
        cta: {gettext("Confirmar el cambio"), url},
        notes: [gettext("Si no pediste este cambio, ignora este correo.")]
      })
    end)
  end
end
