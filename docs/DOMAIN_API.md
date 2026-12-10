# DOMAIN API — `QuienEsMiAmigoInvisible.Groups`

Contrato del dominio de grupos (SPEC secciones 3–14) para LiveViews,
worker de notificaciones y futuros consumidores. Fuente de verdad del
comportamiento: `docs/SPEC.md`; este documento fija la firma y los
valores de retorno estables.

Módulo: `QuienEsMiAmigoInvisible.Groups` (fachada pública única, con
esquemas `Groups.Group`, `Groups.Membership`, `Groups.Exclusion`,
`Groups.Conversation`, `Groups.Message`, `Groups.Notification` y el
algoritmo puro `Groups.Draw`). Los chats y la bandeja viven en
`Groups.Chat` y `Groups.Inbox` (la fachada delega en ellos); las
transacciones con bloqueo en `Groups.Tx` y los avisos PubSub/push en
`Groups.Events` (internos).

## Convenciones

- **Primer argumento**: siempre `QuienEsMiAmigoInvisible.Accounts.Scope`
  (generado por phx.gen.auth; `scope.user` es el usuario autenticado).
- **Autorización en el dominio**: toda función verifica pertenencia y
  rol aquí. La UI nunca filtra secretos porque **nunca los recibe**.
- **IDs**: UUID para grupos, membresías, exclusiones, conversaciones,
  mensajes y notificaciones (no enumerables). `user_id` es bigserial de
  cuentas. Los UUID llegan como strings y se validan (`:invalid_id`).
- **Errores**: `{:error, atomo}`, `{:error, changeset}` o
  `{:error, mapa}` (`%{invalid_emails: [...]}` / `%{already_members: [...]}`).
  El acceso a recursos ajenos o inexistentes es siempre
  `{:error, :not_found}` (sin revelar existencia).
- **Transacciones**: toda mutación bloquea la fila del grupo con
  `SELECT ... FOR UPDATE` (serializa mutaciones del mismo grupo) y es
  atómica. Enviar mensajes y entregar emails lo bloquean en modo
  compartido (`FOR SHARE`): no se esperan entre sí, pero sí a las
  mutaciones. Los avisos PubSub se emiten **tras el commit**.
- **Cifrado en reposo**: `Message.body` y `Membership.wishlist` se
  guardan cifrados (AES-256-GCM, `QuienEsMiAmigoInvisible.Vault`, tipo
  `Encrypted.Text`); los DTOs los devuelven en claro. No se pueden buscar
  ni comparar en SQL.
- **Estados de grupo**: `"invitando"` → `"sorteado"` | `"cancelado"`.
  `"archivado"` es la capa `archived_at` sobre `"sorteado"`.
- **Estados de membresía**: `"pendiente"`, `"aceptada"`, `"rechazada"`,
  `"caducada"` (cancelación), `"expulsada"`, `"salido"`.

---

## Grupo

### `create_group(scope, attrs) → {:ok, %{group: Group, membership: Membership}} | {:error, changeset}`

Crea el grupo y la membresía aceptada del creador. `attrs`: `name`
(3–60, obligatorio), `mode` (`"clasica"` | `"ciega"`, obligatorio,
inmutable), `budget_enabled` + `budget_amount` (> 0) + `budget_currency`
(`EUR|USD|GBP`, default `EUR`), `date_enabled` + `exchange_date` +
`exchange_place`, `welcome_message` (≤ 500), `wishlist_enabled`.
`creator_user_id` lo fija el dominio desde el scope.

### `change_group(group, attrs) → changeset`

Changeset de formulario (creación si `group` no persistió, edición según
estado en caso contrario). Sin efectos.

### `update_group(scope, group_id, attrs) → {:ok, Group} | {:error, :only_creator | :already_drawn | :group_cancelled | :not_found | changeset}`

Solo el creador. Campos editables por estado:

| Estado | Campos |
|---|---|
| `invitando` | `name`, `budget_*`, `date_enabled`, `exchange_date`, `exchange_place`, `welcome_message`, `wishlist_enabled` |
| `sorteado` | solo `exchange_date`, `exchange_place` |
| `cancelado` | nada |

Cualquier intento de tocar un campo no permitido (incluida `mode`) añade
error al changeset en vez de ignorarse. Cambiar fecha/lugar post-sorteo
inserta un mensaje de sistema en las conversaciones activas.

### `transfer_creator(scope, group_id, to_membership_id) → {:ok, Group} | {:error, ...}`

Corona a una membresía aceptada. Válido en `invitando` y `sorteado`.
Errores: `:only_creator`, `:not_found`, `:target_not_accepted`,
`:already_creator`, `:already_drawn`, `:group_cancelled`. Necesario para
que el creador pueda abandonar un grupo sorteado.

### `archive_group(scope, group_id) → {:ok, Group} | {:error, :only_creator | :not_drawn}`

Solo desde `"sorteado"`. Oculta el grupo del dashboard sin borrar chats.
Idempotente.

### `cancel_group(scope, group_id) → {:ok, Group} | {:error, :only_creator | :invalid_status}`

Solo desde `"invitando"`. Pasa invitaciones `pendiente` → `caducada`.
Terminal.

---

## Vistas (DTOs sin secretos ajenos)

### `list_dashboard(scope, opts \\ []) → {:ok, %{groups: [dto], invitations: [dto]}}`

`opts`: `include_archived: true` para ver archivados (default: ocultos).

`groups[i]`: `%{id, name, mode, status, archived?, budget_enabled,
budget_amount, budget_currency, date_enabled, exchange_date,
exchange_place, wishlist_enabled, member_count, role (:creator|:member),
my_membership_id, inserted_at}`.

`invitations[i]` (pendientes para el email de la cuenta, solo en grupos
`invitando`): `%{membership_id, group_id, group_name, mode,
creator_name, welcome_message, budget_enabled, budget_amount,
budget_currency, date_enabled, exchange_date, exchange_place,
wishlist_enabled, invited_at}`.

### `get_group_view(scope, group_id) → {:ok, view} | {:error, :not_found}`

Autoriza al miembro aceptado (por `user_id`) y **también al invitado
pendiente cuyo email coincide exactamente** (normalizado) con el de la
cuenta aunque no tenga `user_id`: así el enlace de invitación del email
renderiza con esta vista + `respond_invitation/3`, sin API extra ni
acceso de terceros (emails distintos: `:not_found`). Al pendiente se le
ocultan roster y conversaciones; su `me` lleva `status: "pendiente"` y
`membership_id` para aceptar/rechazar. Salidos/expulsados/rechazados y
no-miembros: `:not_found`. `view`:

```
%{
  group: %{id, name, mode, status, archived?, budget_enabled, budget_amount,
           budget_currency, date_enabled, exchange_date, exchange_place,
           welcome_message, wishlist_enabled, member_count, created_by_me?, inserted_at},
  me: %{membership_id, status, role (:creator|:member), display_name,
        secret_color,          # solo el PROPIO, solo ciega+sorteado
        wishlist,              # la propia
        wishlist_enabled?, wishlist_editable?, can_leave?},
  roster: [                    # cargado por query sin colores/wishlists ajenos
    %{membership_id, status: "aceptada", name, is_creator?} |
    %{membership_id, status: "pendiente", email: "ob***fuscado", is_creator?: false}
  ],
  exclusions: nil | [%{id, giver_membership_id, receiver_membership_id,
                       giver_name, receiver_name}],   # solo creador, solo invitando
  conversations: [],   # solo sorteado + aceptado; ver debajo
  draw_readiness: nil | map   # solo creador, solo invitando
}
```

`conversations[i]` (las dos del miembro): `%{id, side: :giving|:receiving,
status: "active"|"closed", closed_reason, label}` donde `label` es el
nombre del destinatario en clásica, su color en ciega, y **siempre nil**
en la vista `:receiving`. Las conversaciones **cerradas** por abandono
se listan con `label: nil` (genérica "cerrada": no se exponen el
nombre/color/wishlist actuales del antiguo receiver). Nunca incluye
wishlist ajena (eso va en `get_conversation/2`).

**Anti-fugas garantizado**: ni el creador ni nadie recibe el mapa
completo de asignaciones o de colores. Tests de fuga en
`groups_draw_test.exs` lo verifican.

---

## Invitaciones y membresías

### `parse_emails(blob) → [email]`

Divide un blob pegado (comas, espacios, saltos, `;`), normaliza
(trim+downcase) y deduplica.

### `invite(scope, group_id, emails, opts \\ []) → {:ok, result} | {:error, reason}`

Creador o miembro aceptado con permiso (`set_can_invite/4`), solo
`"invitando"`, lote **atómico** (≤ `@member_limit` = 50
miembros activos, **incluidas las reinvitadas**: nuevas + reinvitadas +
activos actuales ≤ 50). `opts`: `resend: true` re-encola la notificación de
invitación de los ya pendientes (máx. 1/día por `dedup_key`).

`result`: `%{invited: [%{membership_id, email, status}],
reinvited: [...], skipped: [...]}` — reinvierta
`rechazada`/`salido`/`expulsada` a `pendiente` (fresca: sin
`user_id`/wishlist/color). Todos los invitados reciben email, tengan
cuenta o no (con cuenta, además la ven en su panel). Guarda quién
escribió cada email (`invited_by_user_id`).

### `invite_link(scope, group_id) → {:ok, token}` · `reset_invite_link(scope, group_id) → {:ok, token}`

Enlace de invitación del grupo (`/join/<token>`, token aleatorio de 128
bits). `invite_link` lo crea si no existe; para quien puede invitar y solo
en `"invitando"`. `reset_invite_link` (solo creador) lo cambia: el anterior
deja de valer. La vista del grupo lo incluye (`group.invite_token`) solo
para quien puede invitar.

### `get_invite_preview(token) → {:ok, preview} | {:error, :not_found}`

Sin sesión: lo que enseña la página del enlace (nombre del grupo, quién lo
organiza, modalidad, bienvenida, presupuesto/fecha y `open?`). Nada de
miembros ni emails.

### `join_by_link(scope, token) → {:ok, %{group_id, joined?}} | {:error, reason}`

Entra con la cuenta de la sesión: nueva membresía aceptada, acepta la
invitación pendiente a su email o reactiva a quien salió/rechazó;
`joined?: false` si ya estaba. Errores: `:not_found` (enlace inexistente o
cambiado), `:already_drawn`, `:group_cancelled`, `:expelled`,
`:member_limit_exceeded`.

### `list_invite_contacts(scope, group_id) → [email]`

Sugerencias al invitar: emails que el propio usuario ha invitado antes en
cualquier grupo, recientes primero, sin los ya activos en este grupo ni
el suyo (máx. 200). Nunca emails escritos por otras personas.

Errores: `{:error, %{invalid_emails: [...]}}`,
`{:error, %{already_members: [...]}}`, `:self_invite`,
`:member_limit_exceeded`, `:no_emails`, `:cannot_invite`,
`:already_drawn`, `:group_cancelled`, `:not_found`.

### `set_can_invite(scope, group_id, membership_id, boolean) → {:ok, dto} | {:error, reason}`

Otorga o retira a un miembro aceptado el permiso de invitar. Solo el
creador, solo en `"invitando"`, nunca al propio creador ni a pendientes.
El permiso es **solo invitar**: expulsar, sortear, bloqueos y resto de
poderes siguen siendo del creador.

Errores: `:only_creator`, `:invalid_status`, `:already_drawn`,
`:already_creator`, `:grant_not_accepted`, `:not_found`.

### `respond_invitation(scope, membership_id, :accept | :reject) → {:ok, dto} | {:error, reason}`

Solo la cuenta cuyo email coincide exactamente (normalizado) con el
invitado — si no, `:email_mismatch`. Solo `pendiente` (`:invalid_status`
en otro caso) y solo en grupos `invitando`. Al aceptar: vincula
`user_id`, fija `display_name` (de la cuenta) y `joined_at`. Rechazar es
definitivo para esa invitación (el creador puede reinvitar).

La membresía se recarga por id **dentro** del lock del grupo (nunca se
valida sobre una lectura pre-lock rancia). Identidad aceptada =
`user_id` (índice único parcial `(group_id, user_id) WHERE user_id IS
NOT NULL`): si la cuenta ya tiene otra membresía activa en el grupo
(típico tras cambiar el email confirmado y recibir invitación nueva),
aceptar devuelve `:already_member`; si la anterior es terminal
(`rechazada`/`expulsada`/`salido`) se reconcilia pre-sorteo
desvinculando el `user_id` de la vieja y vinculando la nueva — nunca
hay duplicados ni sorteo doble. Rechazar no vincula `user_id` si el
hueco ya está ocupado.

### `remove_member(scope, group_id, membership_id, opts \\ []) → {:ok, dto} | {:error, reason}`

Creador expulsa. En `invitando`: pendientes y aceptados (nunca al creador:
`:cannot_remove_creator`), borra sus bloqueos, estado `expulsada`. Quitar
un **pendiente** también puede hacerlo un miembro con permiso de invitar
(`:cannot_invite` si no lo tiene); expulsar aceptados sigue siendo solo
del creador (`:only_creator`). En
`sorteado`: aceptados solamente, dispara **reparación de cadena**; si
quedarían 2 exige `confirm_two_left: true` (si no:
`:confirm_two_left`); ciclo recíproco → `:reciprocal_cycle` sin cambios.

### `leave_group(scope, group_id, opts \\ []) → {:ok, dto} | {:error, reason}`

Auto-abandono. Requiere `aceptada` (si no `:invalid_status`; no se
abandona dos veces). El creador nunca: `:creator_must_transfer`
(transferir corona o cancelar). En `invitando` sale libre (borra sus
bloqueos). En `sorteado` repara cadena (mismas reglas de
`confirm_two_left`/`:reciprocal_cycle` que `remove_member`). Grupo
archivado: `:group_archived` (no hace nada). Cancelado:
`:group_cancelled`. Tras salir, `get_group_view`, `get_conversation` y
`subscribe` devuelven `:not_found` (desaparece del grupo).

---

## Bloqueos (exclusiones)

### `add_exclusion(scope, group_id, %{giver_membership_id: id, receiver_membership_id: id}) → {:ok, dto} | {:error, reason}`

Solo creador, solo `invitando`, solo entre `aceptada` del mismo grupo
(FKs compuestos en BD). Direccional `A → B`. `A → A` → `:self_exclusion`.
Duplicado idempotente (devuelve el existente). Errores: `:only_creator`,
`:already_drawn`, `:group_cancelled`, `:not_found`, `:members_not_accepted`.

`dto`: `%{id, giver_membership_id, receiver_membership_id}` (nombres en
`get_group_view.exclusions`).

### `delete_exclusion(scope, group_id, exclusion_id) → {:ok, dto} | {:error, reason}`

Mismas reglas de permiso/estado.

---

## Sorteo

### `draw_readiness(scope, group_id) → {:ok, readiness} | {:error, :not_found}`

Solo creador. `readiness`: `%{can_draw: bool, reason: nil | :already_drawn |
:group_cancelled | :min_members | :pending_invites | :draw_infeasible,
accepted_count, pending_count, hint_exclusion_ids: [uuid]}`.
`hint_exclusion_ids`: bloqueos cuya eliminación **individual** haría el
sorteo factible (pista accionable sin revelar solución). Con más de 50
bloqueos no se calculan pistas (coste O(V·E) por exclusión): se devuelve
`[]` con el mismo `reason: :draw_infeasible`.

### `draw_group(scope, group_id) → {:ok, Group} | {:error, reason}`

Solo creador, solo `invitando`. Precondiciones: ≥ 3 aceptados
(`:min_members`), 0 pendientes (`:pending_invites`), sorteo factible
(`:draw_infeasible`). Efectos atómicos: una conversación por asignación
(giver → receiver) con mensaje de sistema inicial; colores secretos
únicos en `ciega`; notificación `drawn` por miembro; `status: "sorteado"`
+ `drawn_at`. Idempotente ante doble clic: `{:error, :already_drawn}`.

El mapa completo nunca sale del dominio: cada uno consulta
`get_group_view`/`get_conversation` y recibe solo lo suyo.

---

## Wishlist

### `update_wishlist(scope, group_id, %{wishlist: text}) → {:ok, %{wishlist: text}} | {:error, reason}`

Requiere membresía aceptada (`:not_member`), wishlist activada
(`:wishlist_disabled`), grupo vivo (`:group_cancelled` /
`:group_archived`: cancelado y archivado son solo lectura) y no haber
pasado la fecha de entrega (`:wishlist_locked`). La fecha solo vence
cuando está **activada** (`date_enabled: true`): una `exchange_date`
huérfana tras apagar la fecha no bloquea. Sin fecha activada nunca
vence. Máx. 5000 chars. Solo la lee el giver correspondiente vía
`get_conversation/2`.

---

## Chats

### `get_conversation(scope, conversation_id) → {:ok, dto} | {:error, :not_found}`

Solo participantes con membresía aceptada (supervivientes). `dto`:

```
%{
  id, group_id, side: :giving | :receiving,
  status: "active" | "closed", closed_reason, can_send?,
  own_color,                       # color propio (solo ciega)
  peer: nil | %{name, color, wishlist},   # solo lado :giving:
                                    #   name → clásica, color → ciega,
                                    #   wishlist → si está activada
  group: %{name, mode, status, budget_enabled, budget_amount,
           budget_currency, date_enabled, exchange_date, exchange_place,
           wishlist_enabled}
}
```

`peer` es `nil` en `:receiving` ("Tu amigo invisible" nunca identifica)
y también en conversaciones **cerradas** (no se expone nombre/color/
wishlist actuales del antiguo receiver; el historial lo leen los
supervivientes, no el salido). `can_send?` es `false` además en grupos
**archivados** (suposición: archivar congela el juego pero conserva los
chats legibles).

### `list_messages(scope, conversation_id, opts \\ []) → {:ok, %{messages: [dto], has_more?: bool}} | {:error, :not_found | :invalid_cursor}`

Página de los últimos 30 mensajes en orden cronológico (los más recientes
al final). Los timestamps de mensajes tienen precisión de microsegundos
(`utc_datetime_usec`): envíos rápidos dentro del mismo segundo quedan
ordenados por inserción de forma estable. `opts`: `before_id:` (ID del
mensaje más antiguo visible) pagina hacia atrás — devuelve exactamente
los mensajes estrictamente anteriores al cursor. `dto`: `%{id, role:
"user"|"system", body, inserted_at, mine?: bool}` — **sin IDs de autor**;
`mine?` es lo único que distingue emisor/receptor.

### `send_message(scope, conversation_id, %{body: text}) → {:ok, dto} | {:error, :not_found | :conversation_closed | :group_archived | changeset}`

Solo participantes aceptados de una conversación activa en un grupo
`"sorteado"` y no archivado (`:group_archived`: solo lectura). Texto
1–2000 chars (trim). Sin editar/borrar. Emite `{:message_created,
group_id, %{conversation_id: id, message_id: id}}` tras el commit,
`{:inbox, :message_created, %{conversation_id, message_id,
sender_user_id}}` en la bandeja de los dos participantes y el push a la
otra persona.

### `get_message(scope, conversation_id, message_id) → {:ok, dto} | {:error, :not_found}`

Un mensaje de la conversación con el mismo `dto` y reglas que
`list_messages/3`: para insertar en vivo solo el que acaba de llegar.

### `list_inbox(scope, opts \\ []) → [dto]`

Bandeja: todas las conversaciones del usuario en los grupos donde tiene
membresía aceptada, ordenadas por último mensaje (más reciente primero).
DTO `%{id, group_id, group_name, group_mode, side, status, can_send?,
peer_name, peer_color, unread_count, last_activity_at, last_message}`
con `last_message: %{body, role, inserted_at, mine?} | nil`. Mismas
reglas de anonimato que `get_conversation/2`: `peer_name` solo en
clásica y `peer_color` solo en ciega, y solo del lado `:giving` en
conversaciones activas. `only: conversation_id` limita a una.

### `count_unread_messages(scope) → integer`

Mensajes de la otra persona posteriores a tu última lectura, en todas
tus conversaciones. Los mensajes de sistema no cuentan.

### `mark_conversation_read(scope, conversation_id) → :ok | {:error, :not_found}`

Fija la lectura de tu lado (`giver_last_read_at` o
`receiver_last_read_at`) al último mensaje existente, no a "ahora". Si
cambia algo emite `{:inbox, :read, %{conversation_id: id}}` a tu propia
bandeja.

---

## PubSub

### `subscribe(scope, group_id) → :ok | {:error, :not_found}`

Suscribe el proceso al topic con la misma autorización que
`get_group_view/2`: membresía aceptada por `user_id` o invitación
pendiente por email exacto. Salidos/expulsados/rechazados y terceros:
`:not_found`. Topic: `Groups.topic(group_id)` → `"groups:<uuid>"`.

Eventos (forma `{:groups, evento, group_id, meta}`, solo IDs; recargar
con permisos al recibirlos — la pertenencia se re-verifica en cada
query, así un socket abierto de un expulsado muere al siguiente evento):

| Evento | meta |
|---|---|
| `:group_updated` | `%{}` |
| `:memberships_updated` | `%{}` |
| `:membership_updated` | `%{}` |
| `:drawn` | `%{}` |
| `:access_revoked` | `%{membership_id: uuid}` |
| `:conversation_updated` | `%{conversation_id: uuid}` o `%{}` |
| `:message_created` | `%{conversation_id: uuid, message_id: uuid}` |

### `claim_push_notification(scope, conversation_id) → {:ok, inbox_dto, alert?} | :skip`

Decide el aviso push de un chat para el lado del usuario. `:skip` si no
le queda nada sin leer (el último mensaje es suyo o ya lo leyó en otro
dispositivo). Si no, devuelve el DTO de `list_inbox/2` y `alert?`: el
aviso suena si es el primero desde la última lectura o si el último que
sonó fue hace un minuto o más (reserva atómica sobre `*_pushed_at`, hora
del último mensaje avisado con sonido); si no, se envía en silencio y
solo actualiza el texto del aviso del chat. La usa
`QuienEsMiAmigoInvisible.Push` tras cada mensaje (el push solo sale si
además el usuario no está mirando la app, ver `Push.active?/2`, y tiene
algún navegador suscrito).

### `subscribe_inbox(scope) → :ok`

Bandeja del propio usuario (topic `"inbox:<user_id>"`). Eventos con la
forma `{:inbox, evento, meta}`, solo IDs:

| Evento | Cuándo | meta |
|---|---|---|
| `:message_created` | mensaje nuevo en uno de tus chats (tuyo o de la otra persona) | `%{conversation_id: uuid, message_id: uuid, sender_user_id: id}` |
| `:read` | marcaste un chat como leído (otras pestañas) | `%{conversation_id: uuid}` |
| `:refresh` | `:drawn`, `:conversation_updated`, `:access_revoked` o `:group_updated` en un grupo donde tienes membresía | `%{}` |

`QuienEsMiAmigoInvisibleWeb.InboxNotifier` (on_mount de la sesión
autenticada) consume estos eventos: contador de la cabecera y toast de
mensaje nuevo.

---

## Notificaciones (outbox, SPEC 11)

Tabla `groups_notifications` (schema `Groups.Notification`): `id` UUID,
`group_id`, `membership_id` (destinatario), `kind`
(`invitation|drawn|reassigned|reminder`), `dedup_key` único, `payload`
(sin secretos), `delivered_at`, `attempts` (default 0).

- El dominio **solo encola** (insert `on_conflict: :nothing` por
  `dedup_key`; un `{:error, changeset}` hace rollback de la transacción
  de negocio completa: la notificación nunca se pierde en silencio)
  dentro de las mismas transacciones de negocio. Nunca envía email.
- Identidad de entrega: `invitation` va siempre al email invitado
  (`membership.email`, la membresía sigue pendiente); `drawn`,
  `reassigned` y `reminder` van al email **actual** de la cuenta
  vinculada por `user_id` (consultado en `Notifications.build_email`),
  no al histórico de la invitación.
- Dedup keys: `invitation:<membership>[::<n>|::<fecha>]`,
  `drawn:<group>:<membership>`, `reassigned:<conversation>:<membership>`,
  `reminder:<group>:<membership>:<fase>:<fecha>`.

La entrega (claim, reintentos con backoff, re-verificación) la hace
`QuienEsMiAmigoInvisible.Notifications` (ver `docs/NOTIFICATIONS.md`).
Desde el dominio:

- `enqueue_exchange_reminders(today \\ Date.utc_today()) → {:ok, count}` —
  encola `reminder` a 3 días vista (`three_days`) y el día de la entrega
  (`same_day`) por miembro aceptado; idempotente por dedup; cambiar la
  fecha habilita un nuevo ciclo; ignora grupos sin fecha, cancelados,
  archivados o no sorteados. Llamarlo desde un cron/GenServer diario.

---

## Reglas duras implementadas (tests asociados)

- Derangement con restricciones direcionales, aleatorio e irreversible;
  imposibilidad sin sorteo parcial (`groups_draw_test.exs`).
- Reparación local `P → Q`: resto intacto, chats del eslabón cerrados
  (legibles), nueva conversación con mensajes de sistema, notificaciones
  `reassigned` a P y Q; 3→2 con confirmación; ciclo recíproco rechazado
  sin cambios (`groups_draw_test.exs`, `groups_concurrency_test.exs`).
- Privacidad: roster ofuscado (pendientes) incluso para el creador;
  wishlist solo para el giver; colores ciega solo propio+destino
  (tests de fuga); mensajes sin IDs de autor; creador sin super-poder
  de lectura (`groups_test.exs`, `groups_chat_test.exs`).
- Idempotencia/atomicidad: invitaciones por lotes, doble sorteo,
  constraints de BD (parciales y compuestos) como última línea
  (`groups_concurrency_test.exs`).
- Outbox con dedup y payloads sin secretos (`groups_notifications_test.exs`).
