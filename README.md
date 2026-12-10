# quien-es-mi-amigo-invisible

Web app en **Elixir + Phoenix LiveView** para jugar al Amigo Invisible con tus amigos.
Especificación funcional: `docs/SPEC.md`.

## Idea (resumen)

1. **Cuentas:** email + password, o con Google (mismo email = misma cuenta).
2. **Crear partida:** el creador invita por email, con modalidad fija
   (clásica o ciega por colores) y opcionales (presupuesto, fecha, wishlist).
3. **Lobby:** quién se ha unido, quién falta; bloqueos direccionales del creador.
4. **Sorteo:** derangement con restricciones, aleatorio, secreto e irreversible.
5. **Doble chat anónimo por asignación:** "a quién regalo" / "quién me regala",
   en tiempo real. Abandono post-sorteo = reparación de cadena, sin re-sorteo.

## Stack

- Elixir 1.20 (>= 1.17) + OTP 29 · Phoenix 1.8 + LiveView
- PostgreSQL 17 + Ecto
- Auth: `mix phx.gen.auth` + Google OAuth (env `GOOGLE_*`)
- Mailer: Swoosh — dev: buzón local `/dev/mailbox`; prod: Amazon SES SMTP
- Frontend: Tailwind + esbuild (chats en tiempo real con PubSub)
- Tests: ExUnit + LiveViewTest

## Idiomas: un locale por dominio (es/en)

La app es bilingüe con **un dominio por idioma**, misma instancia y misma
base de datos:

| Dominio | Idioma |
|---|---|
| `amigoinvisible.akorda.es` | español (`es`, idioma fuente) |
| `secretsanta.akorda.es` | inglés (`en`) |

- **El host decide el idioma** (`QuienEsMiAmigoInvisibleWeb.Locale`, plug a
  nivel de endpoint + hook `on_mount` para LiveViews): no hay redirecciones
  automáticas ni rutas `/es` `/en`. En dev: `localhost` = es,
  `en.localhost` = en.
- **Gettext con msgid en español**: el español no necesita `.po` (fallback
  al msgid); `priv/gettext/en/LC_MESSAGES/*.po` lleva las traducciones.
  Los mensajes de changeset se traducen en runtime vía dominio `errors`
  (ver `GettextErrorCatalog` y `GettextSystemCatalog`, que mantienen los
  msgid dinámicos extraíbles).
- **Cambio de idioma**: selector en header/footer → `/locale/switch` → si
  hay sesión, handoff firmado (`Phoenix.Token`, 120 s) a
  `/locale/handoff` del otro dominio, que crea ahí una sesión nueva; sin
  sesión, redirección directa a la misma ruta. Cerrar sesión solo cierra
  el dominio actual (cookies por host).
- **Emails en el idioma del destinatario**: emails de cuenta según
  `users.preferred_locale` (fijado al registrarse); emails del juego
  (invitación, sorteo, reasignación, recordatorio) según `groups.locale`
  (idioma del dominio donde se creó el grupo). Los CTA de cada email
  apuntan al dominio de su idioma.
- **Configuración**: `ES_HOST` / `EN_HOST` en prod (defaults en
  `runtime.exs`); `config :web_hosts` en dev/test.

Google OAuth funciona en ambos dominios registrando los DOS redirect URI
en Google Console y dejando `GOOGLE_REDIRECT_URI` vacío (se deriva del
host de cada petición).

## Desarrollo con Docker (recomendado)

Entorno reproducible con `compose.dev.yml` + `Dockerfile.dev`. El nombre del
proyecto Compose es explícito (`quien-es-mi-amigo-invisible`), así los
contenedores son `quien-es-mi-amigo-invisible-<svc>-1` y no colisionan con
otros proyectos.

> El fichero NO se autodetecta por Docker Compose: usar siempre `-f compose.dev.yml`.

```bash
# Solo la base de datos (desbloquea trabajar en host con mix):
docker compose -f compose.dev.yml up -d db

# Todo (db + app con hot reload):
docker compose -f compose.dev.yml up -d --build

# Logs / estado / parada:
docker compose -f compose.dev.yml logs -f app
docker compose -f compose.dev.yml ps
docker compose -f compose.dev.yml down          # conservando datos
```

Arranque del contenedor `app` (idempotente y reproducible, gestiona
`docker-dev-entrypoint` dentro de `Dockerfile.dev`): instala hex/rebar →
`mix deps.get` (lockfile) → `mix assets.setup` → `ecto.create` +
`ecto.migrate` → `mix phx.server` con watchers. El primer arranque compila
todo y puede tardar varios minutos; los siguientes son rápidos porque
deps/_build/cachés viven en volúmenes nombrados (`deps`, `app_build`,
`mix_cache`, `hex_cache`) y los datos en `db_data`.

- **App:** http://localhost:4080 (publicado `127.0.0.1:4080 -> 4000` interno,
  con healthcheck HTTP; el contenedor escucha `0.0.0.0:4000`).
- **DB:** `127.0.0.1:5545 -> 5432` interno, `postgres/postgres`
  (solo desarrollo), healthcheck `pg_isready`, db
  `quien_es_mi_amigo_invisible_dev` ya creada.
- **Hot reload:** bind mount `.:/app`; cambios de código recargan al guardar
  (LiveView + esbuild/tailwind `--watch`). Los `deps/` y `_build/` del HOST no
  se tocan: el contenedor usa sus propios volúmenes.
- Seeds opcionales: `docker compose -f compose.dev.yml exec app mix run priv/repo/seeds.exs`
- Tests dentro del contenedor: `docker compose -f compose.dev.yml exec app env MIX_ENV=test mix test`

Migraciones y verificaciones dentro del contenedor:

```bash
docker compose -f compose.dev.yml exec app mix ecto.migrate
docker compose -f compose.dev.yml exec app env MIX_ENV=test mix test
docker compose -f compose.dev.yml exec app env MIX_ENV=test mix precommit
docker compose -f compose.dev.yml exec app mix assets.build
```

## Desarrollo en host (sin Docker para la app)

Con la DB del compose levantada (`up -d db`), los defaults de
`config/dev.exs` ya apuntan a `127.0.0.1:5545`:

Si la app de Docker ya esta arrancada, detenla con
`docker compose -f compose.dev.yml stop app` antes de iniciar Phoenix en
el host: ambos usan el puerto reservado 4080.

```bash
mix setup        # deps + ecto.setup + assets
mix phx.server   # http://localhost:4080
```

## Puertos

| Servicio | Host | Contenedor |
|---|---|---|
| Phoenix | `127.0.0.1:4080` | `4000` |
| PostgreSQL | `127.0.0.1:5545` | `5432` |

## Variables de entorno

Copia `.env.example` a `.env` y rellena lo que necesites (compose lo lee
automáticamente; ejecutando en host, expórtalas en tu shell). Sin `.env`,
dev funciona con defaults. **Nunca commitear `.env`.**

| Variable | Default dev | Uso |
|---|---|---|
| `DB_HOST` / `DB_PORT` | `localhost` / `5545` | Ubicación de PostgreSQL (en compose: `db`/`5432`) |
| `PHX_HOST` | `localhost` | Host público para URLs (emails, OAuth) |
| `PHX_IP` | `127.0.0.1` | IP de escucha en host (compose usa `0.0.0.0` interno) |
| `PORT` | `4080` (dev) | Puerto de escucha (compose: `4000` interno) |
| `ES_HOST` / `EN_HOST` | `localhost` / `en.localhost` (dev) | Host público de cada idioma (prod: los dominios reales) |
| `GOOGLE_CLIENT_ID` / `GOOGLE_CLIENT_SECRET` | — | OAuth Google; sin ellas solo email+password |
| `GOOGLE_REDIRECT_URI` | — | Redirect URI autorizada en Google Console |
| `SES_USERNAME` / `SES_PASSWORD` | — | SMTP de Amazon SES (**obligatorias en prod**, fail-fast) |
| `SES_REGION` | `eu-west-1` | Región del relay SES |
| `MAIL_FROM` | — | Remitente único (identidad verificada en SES) |
| `VAPID_PUBLIC_KEY` / `VAPID_PRIVATE_KEY` | clave fija de dev | Notificaciones del navegador (`mix push.gen_vapid`); sin ellas no se ofrecen |
| `MESSAGE_ENCRYPTION_KEY` | clave fija de dev | Cifrado en reposo de mensajes y wishlists (`openssl rand -hex 32`). **Obligatoria en prod**; sin ella no se pueden leer los mensajes guardados: guárdala aparte |
| `MESSAGE_ENCRYPTION_KEY_ID` / `MESSAGE_ENCRYPTION_PREVIOUS_KEYS` | `1` / — | Rotación de la clave: id de la nueva y claves anteriores (`1:hex,2:hex`) para seguir leyendo lo antiguo |
| `DATABASE_URL` / `SECRET_KEY_BASE` / `PHX_HOST` | — | Solo prod |

## Email

- **Dev:** adapter Local de Swoosh; los emails se ven en
  `/dev/mailbox` (dashboard en `/dev/dashboard`).
- **Test:** adapter Test de Swoosh, sin envios externos.
- **Prod:** Amazon SES por SMTP
  (`config/runtime.exs`): TLS con verificación de certificado
  (`cacerts_get` + SNI + `depth: 5`, obligatorio en OTP 26+), y error de
  arranque si faltan `SES_USERNAME`/`SES_PASSWORD` — nunca caer al buzón
   local en producción. Incluye la dependencia `{:gen_smtp, "~> 1.2"}`.
   Si algún día se
  empaqueta en imagen Docker de producción (alpine), instalar
  `ca-certificates` en la etapa runtime o la verificación TLS fallará.

## Estructura

- `compose.dev.yml` — stack de desarrollo (db + app, healthchecks, volúmenes)
- `Dockerfile.dev` — imagen dev reproducible (Elixir 1.20.4 / OTP 29 / trixie)
- `Dockerfile` — imagen de producción (release multi-stage, migra al arrancar)
- `.env.example` — plantilla de variables sin secretos
- `docs/SPEC.md` — especificación funcional (fuente de verdad)
- `docs/I18N_GUIDE.md` — convenciones Gettext (msgid en español)
- `docs/DOMAIN_API.md` — contratos de dominio y permisos
- `docs/NOTIFICATIONS.md` — outbox, recordatorios y reintentos
- `docs/DESIGN.md` — tokens y componentes visuales

## Primer Uso

1. Abre http://localhost:4080/users/register y crea una cuenta con nombre,
   email y una contrasena de al menos 12 caracteres.
2. En desarrollo, abre http://localhost:4080/dev/mailbox para confirmar
   el email. El buzon local sustituye al envio real; no necesitas SES.
3. Inicia sesion, crea un grupo e invita al menos a otras dos cuentas.
   Cada cuenta debe confirmar su email y aceptar su invitacion.
4. Configura los bloqueos y confirma el sorteo irreversible. Abre las
   dos conversaciones para dar y pedir pistas.

Google requiere un cliente OAuth propio con el callback autorizado
`http://localhost:4080/auth/google/callback` y las variables `GOOGLE_*`.
Sin credenciales, la app informa de que Google no esta configurado;
email y contrasena siguen disponibles.

## Producción

El `Dockerfile` construye un release de Phoenix que aplica las migraciones al
arrancar. Variables mínimas: `DATABASE_URL`, `SECRET_KEY_BASE`, `PHX_HOST`,
`MESSAGE_ENCRYPTION_KEY`, `SES_USERNAME`/`SES_PASSWORD` y `MAIL_FROM` (ver la
tabla de variables y `config/runtime.exs`). Los dominios por defecto
(`ES_HOST`/`EN_HOST`) y las etiquetas de afiliado de Amazon
(`AMAZON_ASSOCIATE_TAGS`, `"none"` para quitarlas) se cambian por variables
de entorno.

## Licencia

[MIT](LICENSE).

---

Generado con Phoenix. Ver guías en https://phoenixframework.org
