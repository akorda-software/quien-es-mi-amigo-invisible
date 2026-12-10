# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

# Idiomas: un locale por dominio (ver QuienEsMiAmigoInvisibleWeb.Locale).
# El español es el idioma fuente: los msgid de Gettext están en español y
# `priv/gettext/en/LC_MESSAGES/*.po` lleva las traducciones al inglés.
config :quien_es_mi_amigo_invisible, QuienEsMiAmigoInvisibleWeb.Gettext,
  default_locale: "es",
  locales: ["es", "en"]

# Hosts públicos de cada idioma. En prod runtime.exs los lee de
# ES_HOST/EN_HOST; dev/test usan localhost/en.localhost (ver dev.exs).
config :quien_es_mi_amigo_invisible, :web_hosts,
  es: "amigoinvisible.akorda.es",
  en: "secretsanta.akorda.es"

# Etiquetas de Amazon Afiliados por tienda (enlaces de ideas de regalo del
# sorteo rápido). No son secretas: van en cada enlace. AMAZON_ASSOCIATE_TAGS
# las sustituye en runtime.exs (ver QuienEsMiAmigoInvisibleWeb.GiftShop).
config :quien_es_mi_amigo_invisible, :amazon_tags, %{
  "amazon.es" => "kukapu-21",
  "amazon.com" => "kukapu-20",
  "amazon.co.uk" => "kukapu0e-21"
}

config :quien_es_mi_amigo_invisible, :scopes,
  user: [
    default: true,
    module: QuienEsMiAmigoInvisible.Accounts.Scope,
    assign_key: :current_scope,
    access_path: [:user, :id],
    schema_key: :user_id,
    schema_type: :id,
    schema_table: :users,
    test_data_fixture: QuienEsMiAmigoInvisible.AccountsFixtures,
    test_setup_helper: :register_and_log_in_user
  ]

config :quien_es_mi_amigo_invisible,
  ecto_repos: [QuienEsMiAmigoInvisible.Repo],
  generators: [timestamp_type: :utc_datetime]

# Configure the endpoint
config :quien_es_mi_amigo_invisible, QuienEsMiAmigoInvisibleWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [
      html: QuienEsMiAmigoInvisibleWeb.ErrorHTML,
      json: QuienEsMiAmigoInvisibleWeb.ErrorJSON
    ],
    layout: false
  ],
  pubsub_server: QuienEsMiAmigoInvisible.PubSub,
  live_view: [signing_salt: "9gWMvlZ6"]

# Configure LiveView
config :phoenix_live_view,
  # the attribute set on all root tags. Used for Phoenix.LiveView.ColocatedCSS.
  root_tag_attribute: "phx-r"

# Configure the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :quien_es_mi_amigo_invisible, QuienEsMiAmigoInvisible.Mailer,
  adapter: Swoosh.Adapters.Local

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  quien_es_mi_amigo_invisible: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.0",
  quien_es_mi_amigo_invisible: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
