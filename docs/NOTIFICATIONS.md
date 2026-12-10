# Notifications — outbox de emails y recordatorios (SPEC 11)

Estado: implementado. Módulos propios de este servicio:

- `QuienEsMiAmigoInvisible.Notifications` (`lib/quien_es_mi_amigo_invisible/notifications.ex`)
- `QuienEsMiAmigoInvisible.Notifications.Worker` (`lib/quien_es_mi_amigo_invisible/notifications/worker.ex`)
- Supervisión en `QuienEsMiAmigoInvisible.Application`
- Tests: `test/quien_es_mi_amigo_invisible/notifications_test.exs`

## Modelo mental: productor / consumidor

**Productor = dominio (`Groups`)**. Las mutaciones de negocio encolan filas
`Groups.Notification` **dentro de la misma transacción** (con la fila del
grupo bloqueada con `SELECT ... FOR UPDATE`):

| kind | cuándo se encola | `dedup_key` | `payload` |
|---|---|---|---|
| `invitation` | invitar / reinvitar / reenvío manual (máx. 1/día) | `invitation:<membership_id>[:seq|:fecha]` | `group_name`, `inviter_name`, `mode` |
| `drawn` | al sortear, una por aceptado | `drawn:<group_id>:<membership_id>` | `group_name`, `mode` |
| `reassigned` | reparación de cadena, una por afectado (P y Q), solo el receptor en cada fila | `reassigned:<conversation_id>:<membership_id>` | `group_name` |
| `reminder` | `enqueue_reminders/1` (worker) | `reminder:<group_id>:<membership_id>:<fase>:<fecha>` | `group_name`, `exchange_date` (ISO), `exchange_place`, `phase` (`three_days`\|`same_day`) |

**Consumidor = este servicio**. Nunca envía email desde el dominio.

## API pública (smoke test)

```elixir
Notifications.enqueue_reminders(Date.utc_today()) # produce recordatorios (delega en Groups)
Notifications.deliver_pending()                  # procesa UN lote (100 por defecto)
Notifications.drain()                            # lotes hasta vaciar; {:ok, resumen}
Notifications.pending_count()                    # filas sin delivered_at
```

`enqueue_reminders/1` delega en `Groups.enqueue_exchange_reminders/1`
(propiedad del dominio): recordatorio a 3 días vista y el mismo día de la
entrega (mínimo 1), dedup por receptor+fecha en `dedup_key`, marca
`groups.reminder_sent_on` y bloquea la fila del grupo. Si el creador
cambia la fecha, la clave nueva (fecha distinta) habilita un aviso nuevo.

## Elegibilidad re-verificada antes de cada envío

La fila se reclama y, dentro de la transacción del candidato (con la fila
del grupo ya bloqueada), se re-consulta el estado vigente de membresía y
grupo:

- `invitation`: membresía `pendiente` **y** grupo `invitando`.
- `drawn` / `reassigned` / `reminder`: membresía `aceptada` **y** grupo
  `sorteado` **y** no archivado (`archived_at is null`).
- `reminder` además: `date_enabled` vigente, `payload["exchange_date"] ==
  groups.exchange_date` y `hoy <= exchange_date` (un aviso caduco o sin
  fecha habilitada se suprime). El email usa **siempre** la fecha y el
  lugar vigentes del grupo: si el creador cambia el lugar con la misma
  fecha, el recordatorio sale con el lugar nuevo, no con el del payload.

Si la elegibilidad falla (aceptó, salió, fue expulsado, grupo cancelado o
archivado, fecha cambiada/pasada o deshabilitada), la fila se marca
**terminal** (`delivered_at = now`) sin enviar y no se reintenta: quien
sale o cancela antes del drenaje no recibe el email.

`delivered_at` significa "fila finalizada" (enviada o suprimida), no
siempre "email salió". El resumen de `deliver_pending/1` separa
`delivered` / `skipped` / `failed`.

## Concurrencia y locks (regla de orden contra deadlock)

- **Pre-selección sin lock**: `deliver_pending/1` lee hasta 100 ids
  candidatos en orden determinista (`inserted_at, id`) sin bloquear nada.
- **Cada candidato en su propia transacción**, con el orden de locks del
  dominio:
  1. `SELECT ... FOR UPDATE` de la fila del **grupo** (el mismo lock que
     toma toda mutación del dominio en `with_group_lock/2`).
  2. `SELECT ... FOR UPDATE SKIP LOCKED` de la **notificación**,
     re-verificando `delivered_at`, `attempts` y backoff bajo el lock
     (otro worker pudo finalizarla mientras esperábamos el grupo; en ese
     caso el candidato se descarta sin contar como procesado).
  3. Re-lectura de la membresía con el grupo ya bloqueado.
- Como dominio y consumidor toman los locks en el mismo orden
  (grupo → notificación), no puede formarse ciclo de deadlock. Una
  mutación concurrente del grupo (abandono, cancelación, cambio de
  fecha) o commit-eó **antes** de la re-verificación (fila suprimida) o
  **espera** a que el email termine (el receptor seguía siendo miembro
  en el momento del envío): nunca hay envío con estado intermedio.
- Los locks se mantienen solo durante el envío de **un** email: ningún
  lock de lote sobrevive durante el SMTP. El coste es que las mutaciones
  de ese grupo esperan como máximo un roundtrip de SMTP por candidato.

## Reintentos, backoff y límites

- Un fallo de SMTP incrementa `attempts` y `updated_at` (persistencia
  solo con campos del schema) y la fila **sigue pendiente**: no se pierde
  ante errores del adapter.
- Backoff exponencial persistido vía consulta: un reintento exige
  `updated_at < now() − 30s·2^attempts` (30s, 60s, 120s…).
- Límite: `attempts >= 5` abandona la fila (dead-letter silencioso con
  warning de id, kind y **clase de razón segura** — átomo o módulo de
  excepción, nunca el texto crudo del adapter, que puede contener
  correos o credenciales; sin cuerpo ni destinatario en logs).
- `drain/0` termina de forma natural: cada fila reclamada se entrega, se
  suprime o queda bloqueada por backoff; máximo 200 rondas como cinturón.

## Entrega at-least-once (inevitable)

El envío SMTP ocurre dentro de la transacción del candidato, que
mantiene los locks de grupo y notificación. Si el proceso muere
**después** de que SMTP acepte el email pero **antes** del commit de
`delivered_at`, la fila reaparece como pendiente y se reenvía en el
siguiente tick. Es duplicado posible, pérdida no: la garantía elegida es
at-least-once (coherente con emails transaccionales de baja frecuencia
de esta app; el dedup duro vive en el encolado por `dedup_key`, no en la
entrega).

## Worker y arranque seguro

- GenServer con tick cada 30s (`tick:` en el child spec o Application env
  `:notifications_tick_ms`; 60s es un valor razonable si se quiere).
- `init/1` **no consulta la DB**: programa el primer tick con
  `Process.send_after` tras 5s (`initial_delay:`), para que la app arranque
  aunque la migración de `notifications` aún no exista; cada tick captura
  y loguea errores sin romper el proceso (solo clase de la excepción,
  nunca su mensaje).
- La supervisión la decide el Application env `:notifications_worker`
  (default `true`, **sin leer `Mix.env` en runtime**: seguro en
  releases). `config/test.exs` la fija a `false`, así en `:test` no está
  en el árbol de la app y no ensucia buzones. Override manual:
  `Application.put_env(:quien_es_mi_amigo_invisible, :notifications_worker, true|false)`.
  Los tests lo arrancan con `start_supervised!({Notifications.Worker, tick: 60_000})`
  y disparan `send(pid, :tick)` (sin sleeps), tras
  `Ecto.Adapters.SQL.Sandbox.allow/3`.

## Remitente y textos

- Remitente único: `{"Quien es mi amigo invisible", mail_from}` con el
  mismo nombre visible que los emails de auth. `mail_from` viene de
  Application env `:mail_from` (`MAIL_FROM`, identidad verificada en SES
  en prod); si no está configurado cae a `no-reply@<host del endpoint>`
  (en dev el buzón local no envía correo real).
- Idioma ES, solo texto plano, con enlace `/groups/:id` que **exige
  login** con el email invitado (la UI gestiona el estado pendiente).
- Secretismo por construcción: los textos no incluyen nombres, colores ni
  emails de terceros, ni nada del mapa del sorteo. La invitación nombra
  creador, grupo y modalidad; `drawn` anuncia el sorteo; `reassigned`
  anuncia la reparación sin actores; `reminder` lleva fecha/lugar.
- Logs: nunca cuerpo de email, destinatario ni secretos; solo id, kind y
  clase de razón segura (átomo o módulo; jamás el texto de excepciones
  o adapters, que puede contener correos o credenciales).

## Tests

`notifications_test.exs` cubre: entrega por kind con Swoosh Test adapter
(contenido del email, remitente con fallback y con `:mail_from`), no
fuga de datos de terceros, idempotencia de `deliver_pending/1` y de
`enqueue_reminders/1` (repetido), supresión por cancelación/salida/
archivo antes del drenaje, reminder con fecha cambiada, fecha pasada,
fecha deshabilitada (`date_enabled`) y lugar vigente (no el del
payload), adapter fake que falla y que reviente (attempts + backoff +
dead-letter), independencia por candidato (el fallo de uno no deshace
la entrega de otro), `drain/0` y el worker vía `send(pid, :tick)` con
Sandbox.allow.

La serialización con el dominio se prueba con **conexiones reales con
commit** (`Sandbox.checkout(sandbox: false)`): un adapter que se bloquea
con `receive` simula un SMTP lento mientras sondas `FOR UPDATE NOWAIT`
verifican que la transacción de entrega mantiene los locks de grupo y
notificación, y una cancelación concurrente (`Groups.cancel_group/2`)
espera al commit de la entrega; su commit posterior suprime el
reintento. Todo con handshakes de mensajes y `Task`, sin sleeps.

## Fallas conocidas / operación

- Doble envío posible solo por crash post-SMTP pre-commit (arriba).
- Durante el SMTP de un candidato, las mutaciones de ese grupo esperan
  el lock (máximo un roundtrip de SMTP por email): latencia aceptable
  para esta app, y a cambio no hay envíos con estado a medio commit.
- Dead-letter tras 5 intentos: revisar logs `agotó 5 intentos` y reencolar
  a mano si procede (borrar la fila o resetear `attempts`/`delivered_at`).
- Sin credenciales SES en prod el arranque falla rápido en `runtime.exs`
  (comportamiento deseado del mailer, no de este worker).
