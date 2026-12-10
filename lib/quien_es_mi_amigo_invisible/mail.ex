defmodule QuienEsMiAmigoInvisible.Mail do
  @moduledoc """
  Plantilla común de todos los emails (cuenta y notificaciones del juego).

  Cada email se describe con un mapa y sale en dos versiones con el mismo
  contenido: HTML (cartel amarillo del sitio, en tablas y estilos en línea
  para que lo respeten Gmail, Outlook y compañía) y texto plano.

    * `:subject` — asunto.
    * `:preheader` — línea que los clientes muestran junto al asunto.
    * `:headline` — titular del cartel (va en mayúsculas).
    * `:paragraphs` — lista de párrafos.
    * `:ticket` — opcional; boleto de tinta con `:title` y `:lines`
      (lista de `{etiqueta, valor}` o `{:secret, etiqueta}` para el tachón).
    * `:cta` — `{texto, url}` del botón.
    * `:notes` — letra pequeña bajo el cartel.

  Los textos nunca deben incluir datos de terceros ni del mapa del sorteo:
  lo decide quien llama; esta plantilla solo pinta lo que recibe (escapado).
  """

  import Swoosh.Email

  use Gettext, backend: QuienEsMiAmigoInvisibleWeb.Gettext

  @ink "#131210"
  @yellow "#ffd23f"
  @bone "#f4efe6"
  @muted "#b8b0a4"
  @display "'Archivo Black','Arial Black',Arial,Helvetica,sans-serif"
  @body "'Source Sans 3','Segoe UI',Helvetica,Arial,sans-serif"

  @doc """
  Remitente único de la app (`MAIL_FROM`; sin config, no-reply del host).
  El nombre del remitente va en el idioma del email (`locale`).
  """
  def from(locale) do
    address =
      Application.get_env(:quien_es_mi_amigo_invisible, :mail_from) ||
        "no-reply@" <> (QuienEsMiAmigoInvisibleWeb.Endpoint.config(:url)[:host] || "localhost")

    {sender_name(locale), address}
  end

  defp sender_name("en"), do: "Who's my Secret Santa"
  defp sender_name(_es), do: "Quien es mi amigo invisible"

  @doc """
  Rellena asunto y cuerpos (HTML + texto) de `email` con `content`.

  `content[:locale]` fija el idioma del sobre de la plantilla (atributo
  `lang`, nombre del producto, pie): las traducciones se resuelven con
  el locale del proceso que llama, así que quien compone debe fijarlo
  antes (`Gettext.put_locale/2`). Por defecto, español.
  """
  def compose(%Swoosh.Email{} = email, content) when is_map(content) do
    email
    |> subject(content.subject)
    |> html_body(html(content))
    |> text_body(text(content))
  end

  # ------------------------------------------------------------------
  # Texto plano
  # ------------------------------------------------------------------

  defp text(content) do
    ticket =
      case content[:ticket] do
        nil ->
          []

        ticket ->
          lines =
            Enum.map(ticket[:lines] || [], fn
              {:secret, label} -> "#{label}: ████ (#{gettext("solo lo ves dentro de la app")})"
              {label, value} -> "#{label}: #{value}"
            end)

          [Enum.join([ticket.title | lines], "\n")]
      end

    {label, url} = content.cta

    [
      String.upcase(content.headline),
      content.paragraphs,
      ticket,
      "#{label}:\n#{url}",
      content[:notes] || [],
      "—\n#{brand_name(content)} · by Akorda · https://akorda.es"
    ]
    |> List.flatten()
    |> Enum.join("\n\n")
    |> Kernel.<>("\n")
  end

  defp brand_name(_content), do: gettext("Quién es mi amigo invisible")

  # ------------------------------------------------------------------
  # HTML
  # ------------------------------------------------------------------

  defp html(content) do
    {cta_label, cta_url} = content.cta
    # Los assets (fuentes, logo) salen siempre del dominio principal;
    # el enlace del pie sí apunta al dominio del idioma del destinatario.
    base = QuienEsMiAmigoInvisibleWeb.Endpoint.url()
    lang = content[:locale] || "es"

    """
    <!DOCTYPE html>
    <html lang="#{lang}">
    <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <meta name="color-scheme" content="light only">
    <meta name="supported-color-schemes" content="light">
    <title>#{e(content.subject)}</title>
    <style>
    @font-face { font-family: 'Archivo Black'; font-weight: 400 900; src: url('#{base}/fonts/archivo-black.woff2') format('woff2'); }
    @font-face { font-family: 'Source Sans 3'; font-weight: 200 900; src: url('#{base}/fonts/source-sans-3.woff2') format('woff2'); }
    </style>
    </head>
    <body style="margin:0;padding:0;background:#{@ink};-webkit-text-size-adjust:100%;">
    <div style="display:none;max-height:0;overflow:hidden;opacity:0;color:#{@ink};">#{e(content[:preheader] || "")}&#8199;&#65279;&#847;&#8199;&#65279;&#847;&#8199;&#65279;&#847;</div>
    <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="background:#{@ink};">
    <tr><td align="center" style="padding:32px 14px 40px;">
    <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="max-width:560px;">
    #{logo_row(base)}
    <tr><td style="background:#{@yellow};border-radius:12px;padding:34px 30px 30px;color:#{@ink};">
    <h1 style="margin:0 0 18px;font-family:#{@display};font-size:38px;line-height:1;letter-spacing:-1px;text-transform:uppercase;font-weight:900;color:#{@ink};">#{e(content.headline)}</h1>
    #{Enum.map_join(content.paragraphs, "\n", &paragraph/1)}
    #{ticket(content[:ticket])}
    <table role="presentation" cellpadding="0" cellspacing="0" border="0" style="margin:26px 0 0;">
    <tr><td style="background:#{@ink};border-radius:8px;">
    <a href="#{e(cta_url)}" style="display:inline-block;padding:15px 24px;font-family:#{@body};font-size:17px;font-weight:700;line-height:1;color:#{@yellow};text-decoration:none;border-radius:8px;">#{e(cta_label)} &rarr;</a>
    </td></tr></table>
    <p style="margin:22px 0 0;font-family:#{@body};font-size:13px;line-height:1.5;color:#{@ink};opacity:0.72;">#{e(gettext("¿No funciona el botón? Copia este enlace en tu navegador:"))}<br><a href="#{e(cta_url)}" style="color:#{@ink};word-break:break-all;">#{e(cta_url)}</a></p>
    </td></tr>
    #{notes(content[:notes] || [])}
    #{footer(base)}
    </table>
    </td></tr>
    </table>
    </body>
    </html>
    """
  end

  defp logo_row(base) do
    """
    <tr><td style="padding:0 2px 22px;">
    <table role="presentation" cellpadding="0" cellspacing="0" border="0"><tr>
    <td style="vertical-align:middle;"><a href="#{e(base)}" style="text-decoration:none;"><img src="#{e(base)}/images/email-logo.png" width="46" height="46" alt="" style="display:block;border:0;border-radius:11px;"></a></td>
    <td style="vertical-align:middle;padding-left:12px;font-family:#{@display};font-weight:900;text-transform:uppercase;color:#{@bone};">
    <div style="font-size:11px;line-height:1.2;letter-spacing:0.5px;">#{e(logo_lead())}</div>
    <div style="font-size:17px;line-height:1.2;margin-top:3px;"><span style="background:#{@yellow};color:#{@ink};padding:2px 6px 0;">#{e(logo_tail())}</span>?</div>
    </td>
    </tr></table>
    </td></tr>
    """
  end

  # El logo reparte el nombre en dos líneas; en inglés el nombre del
  # producto no se parte igual.
  defp logo_lead do
    if Gettext.get_locale(QuienEsMiAmigoInvisibleWeb.Gettext) == "en" do
      "Who's my"
    else
      "¿Quién es mi amigo"
    end
  end

  defp logo_tail do
    if Gettext.get_locale(QuienEsMiAmigoInvisibleWeb.Gettext) == "en" do
      "Secret Santa"
    else
      "invisible"
    end
  end

  defp paragraph(text) do
    ~s(<p style="margin:0 0 14px;font-family:#{@body};font-size:17px;line-height:1.5;color:#{@ink};">#{e(text)}</p>)
  end

  defp ticket(nil), do: ""

  defp ticket(%{title: title} = ticket) do
    lines =
      Enum.map_join(ticket[:lines] || [], "\n", fn
        {:secret, label} ->
          """
          <p style="margin:12px 0 0;font-family:#{@body};font-size:15px;line-height:1.4;color:#{@muted};">#{e(label)}</p>
          <p style="margin:6px 0 0;"><span style="display:inline-block;background:#{@yellow};color:#{@ink};font-family:#{@display};font-size:20px;letter-spacing:4px;padding:6px 14px 4px;">&#9679;&#9679;&#9679;&#9679;</span></p>
          <p style="margin:8px 0 0;font-family:#{@body};font-size:13px;line-height:1.4;color:#{@muted};">#{e(gettext("Solo lo ves tú, dentro de la app."))}</p>
          """

        {label, value} ->
          ~s(<p style="margin:8px 0 0;font-family:#{@body};font-size:15px;line-height:1.45;color:#{@bone};"><span style="color:#{@muted};">#{e(label)}:</span> <strong>#{e(value)}</strong></p>)
      end)

    """
    <table role="presentation" width="100%" cellpadding="0" cellspacing="0" border="0" style="margin:22px 0 0;background:#{@ink};border-radius:10px;">
    <tr><td style="padding:22px 22px 22px;">
    <p style="margin:0;font-family:#{@display};font-size:24px;font-weight:900;line-height:1.05;letter-spacing:-0.5px;text-transform:uppercase;color:#{@yellow};">#{e(title)}</p>
    <div style="margin-top:14px;border-top:2px dashed rgba(244,239,230,0.28);font-size:0;line-height:0;">&nbsp;</div>
    #{lines}
    </td></tr></table>
    """
  end

  defp notes([]), do: ""

  defp notes(notes) do
    items =
      Enum.map_join(notes, "\n", fn note ->
        ~s(<p style="margin:0 0 8px;font-family:#{@body};font-size:14px;line-height:1.5;color:#{@muted};">#{e(note)}</p>)
      end)

    ~s(<tr><td style="padding:22px 6px 0;">#{items}</td></tr>)
  end

  defp footer(_base) do
    year = Date.utc_today().year
    locale = Gettext.get_locale(QuienEsMiAmigoInvisibleWeb.Gettext)
    privacy_path = if(locale == "en", do: "/privacy", else: "/privacidad")
    privacy_url = QuienEsMiAmigoInvisibleWeb.Locale.url_for(locale, privacy_path)

    """
    <tr><td style="padding:26px 6px 0;border-top:0;">
    <p style="margin:0;font-family:#{@body};font-size:12px;line-height:1.6;color:#{@muted};">&copy; #{year} #{e(gettext("Quién es mi amigo invisible"))} &middot; by <a href="https://akorda.es" style="color:#{@bone};font-weight:700;text-decoration:none;">Akorda</a> &middot; <a href="#{e(privacy_url)}" style="color:#{@muted};">#{e(gettext("Privacidad"))}</a> &middot; <a href="mailto:support@akorda.es" style="color:#{@muted};">#{e(gettext("Contacto"))}</a></p>
    </td></tr>
    """
  end

  defp e(value), do: value |> to_string() |> Plug.HTML.html_escape()
end
