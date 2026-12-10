import Config

# config/runtime.exs is executed for all environments, including
# during releases. It is executed after compilation and before the
# system starts, so it is typically used to load production configuration
# and secrets from environment variables or elsewhere. Do not define
# any compile-time configuration in here, as it won't be applied.
# The block below contains prod specific runtime configuration.

# ## Using releases
#
# If you use `mix release`, you need to explicitly enable the server
# by passing the PHX_SERVER=true when you start it:
#
#     PHX_SERVER=true bin/quien_es_mi_amigo_invisible start
#
# Alternatively, you can use `mix phx.gen.release` to generate a `bin/server`
# script that automatically sets the env var above.
if System.get_env("PHX_SERVER") do
  config :quien_es_mi_amigo_invisible, QuienEsMiAmigoInvisibleWeb.Endpoint, server: true
end

# Redirect HTTP→HTTPS en la propia app. Por defecto activo en prod, pero se
# desactiva con FORCE_SSL=false en despliegues tras proxys que terminan TLS
# y hablan HTTP a la app (un proxy intermedio machaca
# x-forwarded-proto y Plug.SSL entraría en bucle de redirecciones).
ssl_redirect? = config_env() == :prod and System.get_env("FORCE_SSL", "true") == "true"
config :quien_es_mi_amigo_invisible, :ssl_redirect?, ssl_redirect?

# Puerto de escucha del endpoint. En dev el default es 4080 (el puerto público
# del host); PORT lo sobrescribe — compose.dev.yml arranca el
# contenedor con PORT=4000 y publica 127.0.0.1:4080->4000.
default_http_port = if config_env() == :dev, do: "4080", else: "4000"

config :quien_es_mi_amigo_invisible, QuienEsMiAmigoInvisibleWeb.Endpoint,
  http: [port: String.to_integer(System.get_env("PORT", default_http_port))]

# ## Google OAuth (opcional, cualquier entorno)
#
# Plomería de variables para el login con Google (la implementación de auth
# lee `Application.get_env(:quien_es_mi_amigo_invisible, :google_oauth)`).
# Sin GOOGLE_CLIENT_ID/SECRET configurados, el flujo queda deshabilitado y
# email+password sigue funcionando. Ver .env.example.
#
# El secreto se acepta como GOOGLE_CLIENT_SECRET o GOOGLE_SECRET (nombre que
# usaban la plantilla de Dokploy y el script de despliegue). Vacías cuentan
# como no puestas.
present_env = fn name ->
  case System.get_env(name) do
    nil -> nil
    value -> if String.trim(value) == "", do: nil, else: String.trim(value)
  end
end

config :quien_es_mi_amigo_invisible, :google_oauth,
  client_id: present_env.("GOOGLE_CLIENT_ID"),
  client_secret: present_env.("GOOGLE_CLIENT_SECRET") || present_env.("GOOGLE_SECRET"),
  redirect_uri: present_env.("GOOGLE_REDIRECT_URI")

# Etiquetas de Amazon Afiliados por tienda para los enlaces de ideas de
# regalo del sorteo rápido. Por defecto las de config.exs; esta variable
# las sustituye: "amazon.es=kukapu-21,amazon.com=otra-20" ("none" = sin).
if amazon_tags_env = present_env.("AMAZON_ASSOCIATE_TAGS") do
  amazon_tags =
    amazon_tags_env
    |> String.split(",", trim: true)
    |> Enum.flat_map(fn pair ->
      case String.split(pair, "=", parts: 2) do
        [host, tag] when host != "" and tag != "" -> [{String.trim(host), String.trim(tag)}]
        _ -> []
      end
    end)
    |> Map.new()

  config :quien_es_mi_amigo_invisible, :amazon_tags, amazon_tags
end

# Remitente único de la app (debe ser identidad verificada en SES en prod).
# En dev no se usa: el mailer Local no envía correo real.
# Solo la dirección (sin "Nombre <...>": el nombre lo pone Mail.from/1).
# En prod una dirección mal formada no arranca: si no, cada envío revienta
# en gen_smtp con {:error, {1, :smtp_rfc5322_parse, ...}}.
mail_from =
  case String.trim(System.get_env("MAIL_FROM") || "") do
    "" -> nil
    address -> address
  end

if config_env() == :prod and
     not (is_binary(mail_from) and mail_from =~ ~r/\A[^\s@<>"]+@[^\s@<>"]+\.[^\s@<>"]+\z/) do
  raise """
  MAIL_FROM must be a plain email address verified in SES (e.g. no-reply@example.com).
  Got: #{inspect(mail_from)}
  """
end

config :quien_es_mi_amigo_invisible, :mail_from, mail_from

if config_env() == :dev do
  # URL pública del endpoint en dev: el navegador entra por el host en 4080
  # (aunque el contenedor escuche en 4000, las URLs se generan para el host).
  # Scheme explícito: Locale.url_for/2 y los saltos entre dominios de dev
  # (localhost ↔ en.localhost) deben salir en http.
  config :quien_es_mi_amigo_invisible, QuienEsMiAmigoInvisibleWeb.Endpoint,
    url: [
      host: System.get_env("PHX_HOST", "localhost"),
      port: 4080,
      scheme: "http"
    ]

  # Reload browser tabs when matching files change.
  config :quien_es_mi_amigo_invisible, QuienEsMiAmigoInvisibleWeb.Endpoint,
    live_reload: [
      web_console_logger: false,
      patterns: [
        # Static assets, except user uploads
        ~r"priv/static/(?!uploads/).*\.(js|css|png|jpeg|jpg|gif|svg)$"E,
        # Gettext translations
        ~r"priv/gettext/.*\.po$"E,
        # Router, Controllers, LiveViews and LiveComponents
        ~r"lib/quien_es_mi_amigo_invisible_web/router\.ex$"E,
        ~r"lib/quien_es_mi_amigo_invisible_web/(controllers|live|components)/.*\.(ex|heex)$"E
      ]
    ]
end

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise """
      environment variable DATABASE_URL is missing.
      For example: ecto://USER:PASS@HOST/DATABASE
      """

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  config :quien_es_mi_amigo_invisible, QuienEsMiAmigoInvisible.Repo,
    # ssl: true,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10"),
    # For machines with several cores, consider starting multiple pools of `pool_size`
    # pool_count: 4,
    socket_options: maybe_ipv6

  # The secret key base is used to sign/encrypt cookies and other secrets.
  # A default value is used in config/dev.exs and config/test.exs but you
  # want to use a different value for prod and you most likely don't want
  # to check this value into version control, so we use an environment
  # variable instead.
  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise """
      environment variable SECRET_KEY_BASE is missing.
      You can generate one by calling: mix phx.gen.secret
      """

  host = System.get_env("PHX_HOST") || "example.com"

  # Dominios públicos por idioma (un locale por dominio, ver
  # QuienEsMiAmigoInvisibleWeb.Locale). PHX_HOST sigue siendo el host
  # "principal" (el español) para URLs por defecto y assets de email.
  es_host = System.get_env("ES_HOST", host)
  en_host = System.get_env("EN_HOST", "secretsanta.akorda.es")

  config :quien_es_mi_amigo_invisible, :web_hosts, es: es_host, en: en_host

  # Notificaciones del navegador (Web Push). Opcional: sin las dos claves
  # la opción no se ofrece y no se envía nada. Genera el par con
  # `mix push.gen_vapid` (una sola vez: cambiarlas invalida las
  # suscripciones existentes).
  config :quien_es_mi_amigo_invisible, :web_push,
    public_key: System.get_env("VAPID_PUBLIC_KEY"),
    private_key: System.get_env("VAPID_PRIVATE_KEY"),
    subject: System.get_env("VAPID_SUBJECT", "mailto:support@akorda.es")

  config :quien_es_mi_amigo_invisible, :dns_cluster_query, System.get_env("DNS_CLUSTER_QUERY")

  config :quien_es_mi_amigo_invisible, QuienEsMiAmigoInvisibleWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    # La app sirve dos dominios públicos: el check de origen del WebSocket
    # de LiveView debe aceptar AMBOS (sin esto, el dominio secundario
    # rechaza la conexión y LiveView entra en bucle de reconexión).
    check_origin: ["https://#{es_host}", "https://#{en_host}"],
    http: [
      # Enable IPv6 and bind on all interfaces.
      # Set it to  {0, 0, 0, 0, 0, 0, 0, 1} for local network only access.
      # See the documentation on https://bandit.hexdocs.pm/Bandit.html#t:options/0
      # for details about using IPv6 vs IPv4 and loopback vs public addresses.
      ip: {0, 0, 0, 0, 0, 0, 0, 0}
    ],
    secret_key_base: secret_key_base

  # ## SSL Support
  #
  # To get SSL working, you will need to add the `https` key
  # to your endpoint configuration:
  #
  #     config :quien_es_mi_amigo_invisible, QuienEsMiAmigoInvisibleWeb.Endpoint,
  #       https: [
  #         ...,
  #         port: 443,
  #         cipher_suite: :strong,
  #         keyfile: System.get_env("SOME_APP_SSL_KEY_PATH"),
  #         certfile: System.get_env("SOME_APP_SSL_CERT_PATH")
  #       ]
  #
  # The `cipher_suite` is set to `:strong` to support only the
  # latest and more secure SSL ciphers. This means old browsers
  # and clients may not be supported. You can set it to
  # `:compatible` for wider support.
  #
  # `:keyfile` and `:certfile` expect an absolute path to the key
  # and cert in disk or a relative path inside priv, for example
  # "priv/ssl/server.key". For all supported SSL configuration
  # options, see https://plug.hexdocs.pm/Plug.SSL.html#configure/1
  #
  # We also recommend setting `force_ssl` in your config/prod.exs,
  # ensuring no data is ever sent via http, always redirecting to https:
  #
  #     config :quien_es_mi_amigo_invisible, QuienEsMiAmigoInvisibleWeb.Endpoint,
  #       force_ssl: [hsts: true]
  #
  # Check `Plug.SSL` for all available options in `force_ssl`.

  # ## Configuring the mailer: Amazon SES over SMTP
  #
  # En prod el mailer NO puede caer silenciosamente al adapter Local: si
  # faltan las credenciales SES se levanta error en el arranque (fail fast)
  # para no enmascarar envíos que nunca salen.
  # Requiere la dependencia {:gen_smtp, "~> 1.2"} en mix.exs (Swoosh SMTP
  # delega en gen_smtp). Ver README.md y .env.example.
  # Cifrado en reposo de mensajes y wishlists (QuienEsMiAmigoInvisible.Vault).
  # Obligatoria: sin ella no se arranca (nunca se guarda nada sin cifrar).
  # Generar con `openssl rand -hex 32` (64 caracteres hex) y guardarla
  # aparte: sin la clave los mensajes cifrados no se pueden leer.
  #
  # Rotación: la nueva va en MESSAGE_ENCRYPTION_KEY con un
  # MESSAGE_ENCRYPTION_KEY_ID nuevo (1 por defecto) y las anteriores en
  # MESSAGE_ENCRYPTION_PREVIOUS_KEYS ("1:hex,2:hex") para seguir leyéndolas.
  decode_encryption_key = fn hex, name ->
    case Base.decode16(String.trim(hex), case: :mixed) do
      {:ok, <<_::binary-32>> = key} -> key
      _ -> raise "#{name} must be 64 hex characters (openssl rand -hex 32)"
    end
  end

  encryption_key =
    System.get_env("MESSAGE_ENCRYPTION_KEY") ||
      raise """
      MESSAGE_ENCRYPTION_KEY is missing.
      Generate one with: openssl rand -hex 32
      """

  # Variables opcionales: vacías cuentan como no puestas.
  encryption_key_id =
    case String.trim(System.get_env("MESSAGE_ENCRYPTION_KEY_ID") || "") do
      "" -> 1
      id -> String.to_integer(id)
    end

  previous_encryption_keys =
    (System.get_env("MESSAGE_ENCRYPTION_PREVIOUS_KEYS") || "")
    |> String.split(",", trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Map.new(fn pair ->
      [id, hex] = String.split(pair, ":", parts: 2)

      {String.to_integer(String.trim(id)),
       decode_encryption_key.(hex, "MESSAGE_ENCRYPTION_PREVIOUS_KEYS")}
    end)

  config :quien_es_mi_amigo_invisible, QuienEsMiAmigoInvisible.Vault,
    current: encryption_key_id,
    keys:
      Map.put(
        previous_encryption_keys,
        encryption_key_id,
        decode_encryption_key.(encryption_key, "MESSAGE_ENCRYPTION_KEY")
      )

  unless System.get_env("SES_USERNAME") && System.get_env("SES_PASSWORD") do
    raise """
    SES_USERNAME and SES_PASSWORD are missing.
    Generate SMTP credentials in AWS Console -> SES -> SMTP Settings.
    """
  end

  ses_region = System.get_env("SES_REGION") || "eu-west-1"
  ses_relay = "email-smtp.#{ses_region}.amazonaws.com"

  config :quien_es_mi_amigo_invisible, QuienEsMiAmigoInvisible.Mailer,
    adapter: Swoosh.Adapters.SMTP,
    relay: ses_relay,
    port: 587,
    username: System.get_env("SES_USERNAME"),
    password: System.get_env("SES_PASSWORD"),
    tls: :always,
    auth: :always,
    no_mx_lookups: true,
    retries: 2,
    # CRÍTICO en OTP 26+ (incl. 29): sin CA store + depth suficiente, el
    # STARTTLS de SES falla con tls_failed / max_path_length_reached.
    tls_options: [
      versions: [:"tlsv1.2", :"tlsv1.3"],
      verify: :verify_peer,
      cacerts: :public_key.cacerts_get(),
      server_name_indication: String.to_charlist(ses_relay),
      depth: 5
    ]

  # Nota Docker prod: si se construye imagen de producción (alpine), incluir
  # `ca-certificates` en la etapa runtime o cacerts_get() devuelve vacío y
  # la verificación TLS contra SES falla.
end
