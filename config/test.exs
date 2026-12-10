import Config

# Only in tests, remove the complexity from the password hashing algorithm
config :bcrypt_elixir, :log_rounds, 1

# Configure your database
#
# La DB de test es la misma instancia que publica compose.dev.yml en
# 127.0.0.1:5545 (DB_HOST/DB_PORT la reubican, p.ej. db:5432 en compose).
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :quien_es_mi_amigo_invisible, QuienEsMiAmigoInvisible.Repo,
  username: "postgres",
  password: "postgres",
  hostname: System.get_env("DB_HOST", "localhost"),
  port: String.to_integer(System.get_env("DB_PORT", "5545")),
  database: "quien_es_mi_amigo_invisible_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below. Sin puerto expuesto.
config :quien_es_mi_amigo_invisible, QuienEsMiAmigoInvisibleWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "woLp4wykwbYM5crsQYbdUACGtX5sp8WpIXq+mYttCi97eR351VU0lZpDtaxe8Dwu",
  server: false

# In test we don't send emails
config :quien_es_mi_amigo_invisible, QuienEsMiAmigoInvisible.Mailer, adapter: Swoosh.Adapters.Test

# Sin worker del outbox en el árbol de la app: los tests lo arrancan con
# start_supervised!/1 y disparan ticks manuales.
config :quien_es_mi_amigo_invisible, notifications_worker: false
config :quien_es_mi_amigo_invisible, quick_draw_janitor: false
# Sin afiliados en los tests, salvo los que la ponen a propósito.
config :quien_es_mi_amigo_invisible, :amazon_tags, %{}

# Dominios por idioma en test (mismos que dev).
config :quien_es_mi_amigo_invisible, :web_hosts,
  es: "localhost",
  en: "en.localhost"

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true

# Web Push desactivado por defecto (sin claves) y síncrono: los tests de
# push ponen claves y un stub de Req.Test.
config :quien_es_mi_amigo_invisible, :web_push, async: false

# Cifrado en reposo (Vault): clave fija solo para tests.
config :quien_es_mi_amigo_invisible, QuienEsMiAmigoInvisible.Vault,
  current: 1,
  keys: %{
    1 =>
      Base.decode16!("cdf89b423202b97caf9c3ab831da68da8f941b16b25606e8b32735250157453a",
        case: :lower
      )
  }
