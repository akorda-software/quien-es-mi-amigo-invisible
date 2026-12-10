# SPEC V1 — quien-es-mi-amigo-invisible

> Documento funcional. Manda sobre `README.md`.
> Audiencia: un agente implementador inteligente. No se impone código ni
> esquema Ecto exacto; se definen **qué debe hacer la app, qué no, y 3-4
> decisiones arquitectónicas determinantes**. El implementador elige el
> cómo técnico dentro de esas constraints.
>
> Idioma de la app: español. Plataforma: web responsive (mobile-first),
> sin app nativa en V1.
>
> Estado de decisiones (debate 2026-09-05): cerradas.

---

## 0. Visión en una frase

Crear un grupo de Amigo Invisible con tus amigos, invitar por email,
bloquear combinaciones que no quieres, sortear, y hablar por chat
anónimo para acertar el regalo sin romper la sorpresa. Con dos
modalidades: **clásica** (sabes a quién regalas) y **ciega por colores**
(nadie sabe a quién regala).

---

## 1. Alcance V1 / No-objetivos

### Entra en V1

1. Cuentas con **email + contraseña y con Google** (un email = una cuenta).
2. Crear grupos con **modalidad fija** (clásica o ciega), nombre obligatorio,
   presupuesto / fecha-entrega / lugar / wishlist como **opcionales
   configurables por el creador**.
3. Invitar por email, lobby con estados, aceptar / rechazar.
4. **Bloqueos direccionales solo del creador**, pre-sorteo.
5. **Sorteo solo por el creador** cuando todos han aceptado (mínimo 3).
   Derangement con restricciones. Irreversible.
6. **Sin re-sorteo total.** Si alguien abandona tras el sorteo se hace
   **reparación de cadena** (sección 7).
7. **Doble vista de chat anónimo** por participante y grupo (sección 9).
8. Emails transaccionales mínimos (sección 11).
9. Dashboard "mis grupos + invitaciones".

### NO entra en V1 (aparcar, no diseñar a medias)

- Re-sorteo total / deshacer sorteo.
- Fotos / adjuntos / audios en el chat. Solo texto en V1.
- Múltiples asignaciones por persona, auto-regalo, grupos anidados.
- Pagos, recogida de dinero, compra integrada.
- App móvil nativa, PWA instalable, notificaciones push.
- Internacionalización (solo ES), modo oscuro dedicado, admin panel.
- Estadísticas, ranking, historial entre años.
- Moderación de mensajes más allá de bloquear/borrar grupo pre-sorteo.

---

## 2. Cuentas y autenticación

### 2.1 Requisitos funcionales

- Registro e inicio con **email + contraseña** (confirmación por email).
- Registro e inicio con **Google (OAuth)**.
- **Un email = una cuenta.** Si un usuario se registró con email+pass y
  luego entra con Google con el mismo email, entra a la misma cuenta
  (vinculación por email verificado de Google). Y viceversa.
- Si una invitación se envió a un Gmail, el invitado puede entrar con
  Google o con email+pass; en ambos casos debe usar **exactamente el
  email invitado** (insensible a mayúsculas y espacios).
- Recuperación de contraseña estándar por email.
- Sesión persistente, cerrar sesión, editar perfil mínimo
  (nombre visible + avatar opcional por inicial, no subido en V1).

### 2.2 Nombre visible vs email

- Cada cuenta tiene: email (identidad única, privado) y nombre visible
  (lo que ven los demás en el lobby y —solo en modo clásico— tu
  destinatario).
- En modo ciego el nombre visible **no se muestra** en los chats
  (se muestra el color, sección 8).

### 2.3 Decisión arquitectónica determinante

- Usar el generador de auth estándar de Phoenix como base y añadir
  Google OAuth encima. No inventar auth propia ni tabla de sesiones
  artesanal. La librería OAuth concreta la elige el implementador.

---

## 3. Grupo (partida)

Un "grupo" = un Amigo Invisible concreto (ej. "Familia Navidad 2026").
Un usuario puede estar en N grupos a la vez. Los grupos son
independientes (chats y sorteo no se mezclan).

### 3.1 Campos

| Campo | Obligatorio | Editable tras crear | Notas |
|---|---|---|---|
| Nombre | Sí | Sí, solo creador, solo pre-sorteo | Ej. 3-60 caracteres |
| Modalidad | Sí | **No, inmutable** | `clasica` o `ciega`. Elegida al crear |
| Presupuesto | Opcional | Sí, solo creador, pre-sorteo | Número + moneda (EUR por defecto). Solo informativo, no se valida compra |
| Fecha de entrega | Opcional | Sí, solo creador, siempre | Fecha + texto libre de lugar (ej. "24 dic, casa abuela"). Dispara recordatorio |
| Mensaje de bienvenida | Opcional | Sí, pre-sorteo | Texto que ven los invitados en el lobby |
| Wishlist activada | Sí (on/off) | Sí, pre-sorteo | Si el creador la activa, cada miembro puede rellenar la suya (sección 10) |
| Estado | Sistema | Sistema | Ver 3.2 |

El creador al crear el grupo decide qué opcionales pide (presupuesto
sí/no, fecha sí/no, wishlist sí/no). Los no activados ni se muestran.

### 3.2 Estados del grupo

1. `invitando` — se pueden invitar / aceptar / rechazar / expulsar
   pendientes. Se pueden editar bloqueos. **No se puede sortear** hasta
   cumplir precondiciones (sección 6).
2. `sorteado` — sorteo hecho. Ya no se puede invitar a nadie nuevo, ni
   editar bloqueos, ni cambiar modalidad, ni borrar el grupo (solo
   archivar). Sí se puede editar fecha/lugar y hacer reparación por
   abandono.
3. `cancelado` — solo desde `invitando`, solo por el creador. Las
   invitaciones pendientes caducan. No borra cuentas, solo el grupo.
4. `archivado` — opcional post-fecha, solo oculta de la lista principal.
   No borra chats.

Sin estado intermedio de "listo": la condición de sorteo se calcula en
vivo (todos aceptados + mínimo 3 + sorteo factible).

---

## 4. Invitaciones y lobby

### 4.1 Invitar

- Solo el creador invita, solo en estado `invitando`, por email (uno o
  varios a la vez, pegando lista separada por comas/saltos).
- Validaciones: formato email válido, no duplicados dentro del grupo
  (case-insensitive), no invitar al propio email del creador (ya es
  miembro), límite razonable por grupo (ej. 50).
- Invitar al mismo email dos veces = idempotente (no duplica, reenvía si
  se pide).
- Cada invitación tiene estado: `pendiente`, `aceptada`, `rechazada`,
  `caducada` (por cancelación), `expulsada`.

### 4.2 Aceptar / rechazar

- **Si el email ya tiene cuenta:** la invitación aparece en su dashboard
  ("Te han invitado a X") + email de aviso. Puede aceptar o rechazar
  con un clic estando logueado. Al aceptar entra al lobby.
- **Si el email no tiene cuenta:** recibe email con enlace a registrarse.
  Debe crear la cuenta **con ese mismo email** (con Google o con
  email+pass). Al completar el registro, la invitación pendiente aparece
  automáticamente. No se permite "unirse con otro email".
- Rechazar es definitivo para esa invitación (el creador puede volver a
  invitar).
- El enlace de invitación por email **no auto-acepta sin login**
  (anti-secuestro de email): siempre exige estar logueado con el email
  invitado.

### 4.3 Lobby (pre-sorteo)

Pantalla del grupo antes del sorteo. Muestra:

- Nombre, modalidad, presupuesto / fecha / lugar si existen, mensaje
  bienvenida, lista de miembros aceptados (nombre visible) y lista de
  pendientes (email ofuscado, ej. `ma***@gmail.com`, para no filtrar
  emails completos a otros invitados).
- Para el creador además: botón invitar, reenviar, expulsar pendiente,
  editor de bloqueos, botón sortear (deshabilitado con motivo si no se
  puede: "faltan 2 por aceptar", "mínimo 3", "sorteo imposible con estos
  bloqueos, quita alguno").
- Para el participante: botón salir del grupo (pre-sorteo), su wishlist
  si está activada, y aviso de "esperando al resto / al sorteo".
- Nadie ve bloqueos de otros (solo el creador los gestiona y ni siquiera
  se muestran a participantes para evitar dramas).

### 4.4 Salir / expulsar pre-sorteo

- Participante puede salir libremente en `invitando`.
- Creador puede expulsar a pendientes y a aceptados (menos a sí mismo)
  en `invitando`. Expulsar a aceptado borra sus bloqueos asociados.
- El creador no puede salir del grupo; para disolverlo debe cancelarlo.

---

## 5. Bloqueos (exclusiones)

### 5.1 Decisión cerrada

- **Solo el creador los crea/edita/borra. Solo pre-sorteo. Direccionales.**

### 5.2 Semántica

- Un bloqueo `A → B` significa "A no puede regalar a B". No implica lo
  contrario: para que tampoco B regale a A hay que crear `B → A`.
- Caso típico pareja: el creador crea los dos sentidos.
- Prohibido `A → A` (rechazar en formulario; el auto-regalo ya está
  prohibido por definición del sorteo).
- Solo entre miembros **aceptados**. Si un miembro sale/expulsado, sus
  bloqueos se borran. Si entra uno nuevo, el creador puede añadir
  bloqueos con él.
- Sin límite de bloqueos, pero el sistema debe avisar **antes de
  sortear** si hacen el sorteo imposible (sección 6.3).

### 5.3 UX mínima

- Selector "X no regala a Y" con dos desplegables de miembros aceptados.
- Lista de bloqueos con borrar. Texto de ayuda con ejemplo de pareja.

---

## 6. Sorteo

### 6.1 Quién y cuándo

- Solo el creador, solo en `invitando`, con un botón explícito +
  confirmación ("¿Seguro? No se puede deshacer").
- Precondiciones (todas):
  1. Al menos **3 miembros aceptados** (creador incluido). Con 2 el juego
     no tiene gracia y se revela solo; se bloquea con mensaje.
  2. **Cero pendientes**: todos los invitados han aceptado o han sido
     expulsados / han rechazado. No se sortea con gente "a medias".
  3. El sorteo es **factible** con los bloqueos (hay al menos una
     solución válida).

### 6.2 Qué garantiza el algoritmo (nivel funcional)

- Es un **derangement con restricciones**: nadie se regala a sí mismo y
  se respetan todos los bloqueos direccionales.
- **Aleatorio**: entre todas las soluciones válidas, cualquiera puede
  salir (sin sesgos como orden alfabético o de creación).
- **Secreto**: ni el creador ve el mapa completo. Cada uno solo conoce
  lo suyo según modalidad (nombre en clásica, color en ciega).
- **Irreversible**: tras confirmar, el grupo pasa a `sorteado` y no hay
  botón de "deshacer" ni "re-sortear todo".

### 6.3 Si es imposible

- El botón muestra "Sorteo imposible con estos bloqueos" y, si es
  posible, una pista accionable sin revelar el mapa (ej. "hay demasiados
  vetos sobre estas 2 personas, prueba a quitar 1").
- Nunca mostrar la solución parcial ni el mapa.

### 6.4 Efectos del sorteo

- Se crean las asignaciones (una por miembro: a quién regala; de ahí se
  deriva quién le regala).
- En modo ciego se generan además los colores secretos (sección 8).
- Se crean las conversaciones de chat vacías (una por asignación).
- Email a todos: "¡Sorteo hecho! Entra a ver a quién regalas / tu color".
- El lobby pasa a vista post-sorteo (sección 12).

---

## 7. Abandono tras el sorteo (reparación de cadena, NO re-sorteo)

Decisión cerrada: **no hay re-sorteo total en V1**. Si alguien falla
tras el sorteo, se repara solo el eslabón roto.

### 7.1 Regla

Sea `L` quien se va, `P` quien regalaba a `L`, y `Q` a quien regalaba `L`:

- Nueva asignación: **`P` pasa a regalar a `Q`**. El resto no cambia.
- Ejemplo en círculo `A → B → C → A`: si se va `B`, queda `A → C → A`.
- Con 3 miembros y 1 abandono quedan 2: el juego pierde sentido
  (se regalan mutuamente y se saben). El sistema debe advertirlo:
  "quedaréis 2, os regalaréis entre vosotros, ¿seguro?". Se permite pero
  con confirmación explícita.

### 7.2 Quién puede provocarla

- El propio participante ("abandonar grupo sorteado", con confirmación).
- El creador ("marcar abandono / expulsar", con confirmación).
- El que se va desaparece del grupo (no ve chats, no recibe más emails).
- La reparación es inmediata y automática al confirmar el abandono.

### 7.3 Efectos en chats y colores

- Se archivan (solo lectura, visibles como "cerrado por abandono") las
  dos conversaciones de `L` y se crean/vinculan las nuevas:
  `P → Q` empieza con historial vacío + mensaje de sistema
  ("Esta conversación se reasignó porque alguien abandonó el grupo").
- No se borra historial ajeno. Nunca se muestra a `Q` quién era `P`
  antes ni quién era `L` (mismo anonimato).
- En modo ciego: el color de `L` desaparece. `P` ahora ve como destino
  el color de `Q`. El color propio de cada uno no cambia (cada uno sigue
  recogiendo su color). No se regeneran colores del resto.

### 7.4 Casos borde

- No se puede abandonar dos veces; abandonar un grupo archivado no hace
  nada.
- Si abandona el creador: el grupo necesita nuevo creador. Regla V1:
  el creador no puede abandonar un grupo sorteado; debe transferir la
  corona a otro aceptado primero (acción explícita). Pre-sorteo tampoco
  puede salir, debe cancelar (sección 4.4).

---

## 8. Modalidades

La modalidad se elige al crear y **no cambia nunca**.

### 8.1 Clásica (la de siempre)

- Cada uno sabe **el nombre** de a quién regala.
- No sabe quién le regala a él.
- Regalo físico lleva el **nombre del destinatario**.
- Chats etiquetados con nombre en la vista "a quién regalo" y como
  "Tu amigo invisible" en la vista "quién me regala".

### 8.2 Ciega por colores (nueva)

Objetivo: que **nadie sepa a quién regala ni quién le regala**, pero el
intercambio físico siga funcionando y se pueda hablar para pedir pistas.

Diseño funcional cerrado:

1. Al sortear, el sistema asigna a cada miembro un **color secreto único**
   dentro del grupo (ej. Rojo, Azul, Verde…; si hay más miembros que
   colores base, compone "Rojo 🔥", "Azul 🌊", etc. Siempre únicos y
   legibles).
2. Cada persona conoce **solo dos colores**:
   - su **propio color** (para recoger su regalo el día D),
   - el **color destino** (a quién tiene que regalar).
3. No conoce: su correspondencia persona↔color (ni la suya vista por
   otros, ni la de su destino), la lista de colores de los demás, ni
   quién le regala.
4. El regalo físico lleva **pegatina con el color destino**, no un nombre.
   El día D se dejan todos los regalos juntos por color y cada uno
   recoge el de su propio color.
5. Chats etiquetados por color ("Hablas con Verde 💚", "Tu amigo invisible
   te escribe"), nunca con nombres.
6. El creador tampoco ve el mapa persona↔color.

Ejemplo con 4: Ana es Roja, Bruno es Azul, Carla es Verde, Dani es
Amarillo. Ana solo sabe "soy Roja, regalo a Verde". No sabe quién es
Verde. Bruno sabe "soy Azul, regalo a Amarillo". Etc. El día D Ana deja
un paquete "Verde" y recoge el "Rojo".

Anti-trampas específico ciego: no mostrar en ningún sitio la lista
completa de colores, ni el orden, ni totales que permitan deducir;
no usar colores predecibles por orden alfabético; no exponer
persona↔color en HTML, APIs ni emails.

### 8.3 Qué ve cada uno (resumen)

|  | Clásica: "a quién regalo" | Clásica: "quién me regala" | Ciega: "a quién regalo" | Ciega: "quién me regala" |
|---|---|---|---|---|
| Título | Nombre destino | "Tu amigo invisible" | "Regalas a: Verde 💚" | "Tu amigo invisible" |
| Subtítulo | Presupuesto/wishlist destino | Tu wishlist si activa | Presupuesto grupo | Tu color propio + recordatorio recogida |
| Regalo lleva | Nombre | — | Color destino | Tu color propio |

---

## 9. Chats anónimos

### 9.1 Modelo funcional (sin código)

- Por cada asignación `P → Q` existe **una conversación**.
- Cada participante la ve dos veces en su bandeja del grupo:
  - **"A quién regalo"** (él como `P`),
  - **"Quién me regala"** (él como `Q`).
- Ver las dos no revela nada cruzado: la vista "quién me regala" nunca
  muestra nombre ni color propio del emisor de forma que lo identifique
  más allá de lo permitido (nombre en clásica-vista-giver sí, pero en
  vista-receiver nunca).

### 9.2 Reglas

- Solo texto en V1 (límite generoso, ej. 2000 caracteres), con hora.
- Tiempo real (al enviar aparece al otro sin recargar) + historial
  persistido al volver a entrar.
- Sin nota de "leído" en V1 (evita presión y deducciones por horarios).
  Sin escribir…/typing en V1 por la misma razón.
- Mensajes de sistema centrados (sorteo, reasignación por abandono,
  cambio de fecha) diferenciados de mensajes de usuario.
- Nadie puede ver chats de asignaciones ajenas. El creador no tiene
  super-poder de lectura.
- Anti-spoiler de UI: en vistas anónimas no mostrar avatar con inicial
  del nombre real (usar icono genérico 🎁), no mostrar email, no linkar
  a perfil.
- Prohibido en V1: editar/borrar mensajes enviados (evita confusiones;
  se valora en V2).

### 9.3 Moderación mínima V1

- Botón "bloquear chat" no existe (rompería el juego). Si hay abuso, el
  afectado abandona (dispara reparación) o el creador expulsa. Suficiente
  para V1 entre amigos.

---

## 10. Presupuesto, fecha/lugar y wishlist

Todos opcionales y controlados por el creador al crear (on/off). Si
están off, ni aparecen.

- **Presupuesto:** número + moneda, texto de ayuda ("orientativo, no se
  controla la compra"). Visible en lobby y en vista "a quién regalo".
- **Fecha y lugar:** fecha + texto libre. Visible en lobby y bandeja.
  Dispara email recordatorio (ej. 3 días antes + el mismo día si el
  implementador lo ve barato; mínimo 1 recordatorio).
- **Wishlist:** si activada, cada miembro tiene un campo de texto libre
  (tallas, gustos, links, "no me regales X"). Visible **solo para su
  giver** (en clásica junto al nombre destino; en ciega junto al color
  destino, sin revelar de quién es). Editable hasta la fecha de entrega.
  No obligatoria: puede estar vacía y el chat lo compensa.

---

## 11. Emails (mínimo viable, no spamear)

Idioma ES. Remitente único de la app. Todos con enlace directo al grupo
(exigiendo login con el email invitado).

1. **Invitación** (al invitar + reenvío manual): qué grupo, quién invita
   (nombre), modalidad, botón aceptar/rechazar o crear cuenta.
2. **Recordatorio pendiente** (opcional, 1 automático a los 3-4 días si
   sigue pendiente; el implementador puede omitirlo si complica cron).
3. **Sorteo hecho** (a todos los aceptados): "entra a ver a quién regalas".
4. **Abandono + reasignación** (solo a `P` y `Q` afectados): "tu destino
   ha cambiado, entra al chat".
5. **Recordatorio de entrega** (si hay fecha): 1 email a todos.
6. **Auth**: confirmación, reset password, (Google no necesita email).

No hay email por cada mensaje de chat en V1.

---

## 12. Navegación y pantallas (qué debe existir, no cómo se pinta)

Rutas funcionales mínimas (nombres exactos los elige el implementador):

- `/` landing pública sencilla (qué es, dos modalidades, CTA crear).
- Registro / login / reset (email+pass + botón Google).
- Dashboard: secciones "Invitaciones pendientes", "Mis grupos" (con
  insignia de estado y modalidad), "Crear grupo".
- Crear grupo: nombre + modalidad (radio con explicación + ejemplo
  colores) + opcionales on/off.
- Grupo `invitando` (lobby, sección 4.3; vista distinta creador/miembro).
- Grupo `sorteado`: cabecera (nombre, modalidad, fecha/lugar,
  presupuesto), dos tarjetas de chat ("A quién regalas" / "Quién te
  regala"), wishlist propia si activa, miembros (sin revelar mapa),
  acciones (abandonar / transferir corona / archivar).
- Vista conversación: historial + caja de envío. Título según tabla 8.3.
- 404/403 amables si intentas entrar a un grupo que no es tuyo.

Diseño: Tailwind, responsive mobile-first, micro-interacciones sutiles.
Sin etiqueta `<script>` inline en plantillas; sin vendor externo por
`src`/`href` (todo por el bundle). Iconos con el componente de iconos
existente, no con librerías de iconos en plantillas.

---

## 13. Privacidad y anti-trampas (requisitos duros)

Son criterios de aceptación, no sugerencias:

1. La asignación de un usuario solo viaja al cliente de ese usuario
   (y solo lo permitido por modalidad). Jamás el mapa completo.
2. El creador no recibe el mapa ni por UI ni por email ni por HTML oculto.
3. En modo ciego, la correspondencia persona↔color no viaja al cliente
   de nadie salvo los dos colores permitidos (propio + destino).
4. Probar explícitamente: entrar como dos usuarios distintos y comprobar
   que el HTML no contiene el nombre/color ajeno (tests de fuga).
5. URLs no enumerables para grupos/chats (no `id` secuencial adivinable
   sin control de pertenencia; toda vista verifica "¿perteneces?").
6. Intentar forzar el sorteo sin cumplir precondiciones devuelve error,
   no sortea a medias.

---

## 14. Validaciones y casos borde (checklist para el implementador)

- Email invitado = email de la cuenta (case-insensitive). No colados.
- No duplicados de email por grupo; no auto-invitación del creador.
- Mínimo 3 aceptados para sortear; mensaje claro con 1-2.
- Bloqueo `A→A` rechazado; bloqueo duplicado idempotente.
- Sorteo con bloqueos imposibles → error accionable, sin sorteo parcial.
- Doble clic en "sortear" no crea doble sorteo (idempotencia).
- Abandono del último eslabón con 3→2 miembros exige confirmación extra.
- Grupo cancelado: invitaciones caducadas, sin sorteo posterior.
- Grupo sorteado: no nuevas invitaciones, no cambio de modalidad, no
  edición de bloqueos.
- Wishlist visible solo para el giver correspondiente.
- Colores únicos por grupo sorteado ciego; si se acaban los nombres base,
  componer variantes únicas.
- Todo texto de usuario escapado (sin HTML inyectado en chats/nombres).

---

## 15. Decisiones arquitectónicas mínimas (solo las determinantes)

El resto lo decide el implementador.

1. **Stack:** Phoenix LiveView + Postgres + Ecto. Chats en tiempo real
   con el PubSub de Phoenix. Sin SPA separada ni API REST pública en V1.
2. **Auth:** base del generador de Phoenix + Google OAuth encima,
   vinculando por email verificado. `Req` para HTTP si hace falta;
   no añadir otro cliente HTTP.
3. **Emails:** el mailer ya incluido (Swoosh). Sin proveedor externo
   obligatorio en dev (buzón local); en prod SES/SMTP según skill
   de email del proyecto.
4. **Algoritmo de sorteo:** función pura y testeable aparte de la web:
   entrada = lista de miembros + bloqueos direccionales; salida =
   asignación válida aleatoria o error de imposibilidad. Con tests de
   aleatoriedad, respeto de bloqueos y no-auto-regalo. La reparación de
   cadena (sección 7) es otra función pura con sus tests.
5. **Privacidad por construcción:** las consultas de asignaciones y
   colores siempre filtradas por "usuario actual + grupo"; ningún
   LiveView carga el mapa completo para luego ocultar en plantilla.

---

## 16. Criterios de aceptación (definición de hecho V1)

- [ ] Puedo crear cuenta con email+pass y con Google con el mismo email
  y caigo en la misma cuenta.
- [ ] Creo grupo clásico y grupo ciego; la modalidad no se puede cambiar
  después.
- [ ] Invito por email a gente sin cuenta; se registran con ese email y
  aparecen en el lobby; si ya tenían cuenta les aparece la invitación.
- [ ] Con <3 o con pendientes no puedo sortear (motivo visible).
- [ ] Como creador creo bloqueos direccionales; `A→B` no impide `B→A`
  salvo que lo cree; `A→A` rechazado.
- [ ] Con bloqueos imposibles el sorteo falla con mensaje útil.
- [ ] Sorteo clásico: veo el nombre de mi destino, él no sabe quién soy;
  tengo las dos vistas de chat y funcionan en tiempo real.
- [ ] Sorteo ciego: solo veo mi color y mi color destino; el regalo se
  etiqueta por color; nadie ve nombres en chats.
- [ ] Abandono tras sorteo: solo se reasigna `P→Q`, el resto intacto,
  con mensaje de sistema; con 3→2 pide confirmación extra.
- [ ] Wishlist/presupuesto/fecha solo aparecen si el creador los activó;
  la wishlist solo la ve mi giver.
- [ ] Ni creador ni terceros ven el mapa en HTML (tests de fuga en verde).
- [ ] Emails mínimos llegan (invitación, sorteo, reasignación,
  recordatorio si hay fecha).
- [ ] `mix precommit` en verde.

---

## 17. V2 / ideas aparcadas (no hacer ahora)

- Re-sorteo total, wishlist con links enriquecidos, fotos en chat.
- Presupuesto con control real, recogida de dinero.
- Recordatorios por chat, notas de leído, typing, editar mensajes.
- Expulsar con motivo, historial entre años, reutilizar grupo ("revancha").
- Múltiples idiomas, PWA/push, panel admin, reportar abuso.

---

## 18. Glosario

- **Grupo/partida:** lo mismo. Un Amigo Invisible concreto.
- **Creador:** quien crea el grupo; único con poderes (invitar, bloqueos,
  sortear, expulsar, transferir corona).
- **Bloqueo `A→B`:** A no puede regalar a B (direccional).
- **Asignación `P→Q`:** P regala a Q.
- **Reparación de cadena:** tras abandonar `L`, quien regalaba a `L`
  pasa a regalar a quien regalaba `L` (sección 7).
- **Modo ciego:** nadie sabe a quién regala; se opera por colores secretos.
