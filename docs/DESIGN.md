---
name: Quién es mi amigo invisible
description: Amigo Invisible en español, cartel de feria, tinta y amarillo.
colors:
  paper: "#131210"
  paper-deep: "#1c1a17"
  paper-edge: "#2e2a26"
  envelope: "#f4efe6"
  stamp-dash: "#ffd23f"
  ink: "#f4efe6"
  ink-soft: "#b8b0a4"
  clay: "#ffd23f"
  clay-deep: "#ffd23f"
  clay-hover: "#f0c400"
  clay-soft: "#3a3418"
  forest: "#e10f4a"
  forest-deep: "#ff5a7a"
  forest-soft: "#3a121c"
  paper-raise: "#242119"
  carmine: "#e10f4a"
  carmine-bright: "#ff6b86"
  carmine-soft: "#3a121c"
  warn: "#ffd23f"
  warn-soft: "#3a3418"
  brand: "#ffd23f"
  primary: "#ffd23f"
  primary-content: "#131210"
  error: "#e10f4a"
typography:
  display:
    fontFamily: "Archivo Black"
    fontSize: "clamp(3.4rem, 16vw, 11rem)"
    fontWeight: 400
    lineHeight: 0.78
    letterSpacing: "-0.06em"
  title:
    fontFamily: "Bricolage Grotesque"
    fontSize: "2rem"
    fontWeight: 700
    lineHeight: 0.95
    letterSpacing: "-0.03em"
  section:
    fontFamily: "Archivo Black"
    fontSize: "clamp(2.2rem, 7vw, 4.4rem)"
    fontWeight: 400
    lineHeight: 0.86
    letterSpacing: "-0.05em"
  body:
    fontFamily: "Source Sans 3"
    fontSize: "1.0625rem"
    fontWeight: 400
    lineHeight: 1.55
    letterSpacing: "normal"
  small:
    fontFamily: "Source Sans 3"
    fontSize: "0.875rem"
    fontWeight: 700
    lineHeight: 1.4
    letterSpacing: "normal"
  caption:
    fontFamily: "Source Sans 3"
    fontSize: "0.75rem"
    fontWeight: 700
    lineHeight: 1.3
    letterSpacing: "normal"
rounded:
  sm: "0.15rem"
  md: "0.2rem"
  lg: "0.35rem"
  pill: "999px"
  bubble: "1rem"
spacing:
  sm: "0.5rem"
  md: "1rem"
  lg: "1.5rem"
  xl: "3rem"
---

# Design

Cartel de feria: campo amarillo a sangre, tipo Archivo Black que se sale del marco, noche de tinta, un rojo carmín. La app opera en tinta con superficies hueso y el amarillo como único acento de acción.

## Color con función

- Amarillo: la acción principal y los sellos. Sobre campos amarillos o cian la acción va en tinta (`btn-ink`).
- Cian: "quién te regala", tus propios mensajes y la información.
- Carmín: solo peligro y error (cancelar, expulsar, salir, mensajes de error). Nunca decorativo.

## Movimiento

- Momento focal de la landing: "Rasca y sortea". SORTEO entra letra a letra y cae un boleto de rasca y gana (tinta, muescas, filete amarillo). La capa es un canvas de látex metálico cálido que se rasca con cursor de moneda, con borde mordido y virutas que caen sobre el cartel. Si nadie toca, una moneda rasca sola un zigzag de pista. Al 42% la capa cae, el nombre se baraja y aterriza en •••• con el sello "SECRETO GUARDADO": el secreto nunca se enseña. "Destapar sin rascar" cubre teclado y lector de pantalla; "Otro boleto" vuelve a empezar. Código: `assets/js/scratch.js`.
- Momento focal de la app: al sortear caen papelillos (lienzo, 4 s, colores del cartel) y la franja de tinta se retira del nombre que te ha tocado. "Tapar" la vuelve a poner.
- Rutina: 150–300 ms con `cubic-bezier(0.16, 1, 0.3, 1)`. El rebote (`--ease-stamp`) solo en sellos.
- Las entradas usan `animation-fill-mode: backwards`: un `transform` persistente convertiría el `position: fixed` del modal en relativo al contenedor.
- `prefers-reduced-motion`: sin coreografías ni papelillos; se conservan color y opacidad.

## Capas CSS

Los componentes viven en `@layer components` y los estilos de elemento en `@layer base`, para que las utilidades de Tailwind (`bg-*`, `text-*`, `m-0`…) puedan ajustarlos. Evitar clases propias que empiecen por `hero-`: el plugin de Heroicons las convierte en iconos.

## Patrones de página

- **Tachón:** un nombre secreto se tapa con una franja (amarilla sobre oscuro, tinta sobre claro) que se desliza. Aparece en el hero y en "A quién regalas".
- **Círculo de reglas** (landing, "Tú pones las reglas"): seis personas en círculo, donde cada hueco regala al siguiente. Las flechas son fijas y al sortear se mueven los nombres. Los interruptores activan bloqueos de ejemplo y las personas afectadas van en cian. La nota aclara que en la app nadie ve el círculo entero. Código: `assets/js/ring.js`.
- **Choques de nombres:** además de `hero-*` (Heroicons), evitar clases que coincidan con utilidades de Tailwind (`ring`, `border`, `shadow`, `outline`, `container`…). Dentro de `@layer components`, una regla con dos clases pisa a una de una sola: vigilar los tamaños de `.logo__mark` dentro del sello.
- **Troquel:** las secuencias (los cuatro pasos) son boletos separados por perforación discontinua, con muescas del color del fondo.
- **Lazo:** el cierre amarillo es el paquete: una cinta cian lo cruza y el lazo en tinta brota con `--ease-stamp` al entrar en pantalla.
- **Acceso** (`<.auth_shell>`): cartel amarillo ligeramente girado con titular propio de cada pantalla y formulario al lado. En móvil, franja superior.
- **Modalidad:** en crear o editar grupo se elige entre los dos carteles de la landing (cian = clásica, amarillo = ciega). Los opcionales son interruptores (`class="switch"`).
- **Identidad** (perfil): tarjeta amarilla con la inicial como sello en tinta y el nombre en Archivo Black.
- **Revelado al hacer scroll:** `data-reveal` añade `.is-in` una sola vez (IntersectionObserver en `app.js`). Sin JS, todo se ve en su estado final.
- **Logo** (`<Layouts.logo>`): el **regalo que espía** (paquete amarillo con la tapa entreabierta y dos ojos asomando) dentro de un **sello de tinta**, siempre amarillo sobre tinta, más el nombre "¿QUIÉN ES TU AMIGO ▇▇▇▇▇▇▇▇?", donde INVISIBLE va tachado por una franja de su mismo color. Al pasar el ratón se destapa la palabra, la tapa se levanta y los ojos miran. En pantallas sin hover (`@media (hover: none)`) la palabra se ve directamente. En la cabecera amarilla de la landing el nombre va en tinta y el sello queda como una pegatina. El favicon (`priv/static/images/logo.svg`) es el mismo sello; la 404 lo usa en grande, levantando la tapa como buscando.
- **Pie global** (root layout): una sola línea discreta. A la izquierda "© año Quién es mi amigo invisible · by Akorda" (enlace a https://akorda.es) y a la derecha Privacidad · Términos · Contacto (support@akorda.es).
- **Mi cuenta** (`/users/settings`; `/users/profile` sirve la misma vista): nombre siempre editable. Email y contraseña solo en modo sudo (10 min); si no, aviso con "Confirmar que soy yo".
- **Lobby**: franja de estado arriba con titular de lo que falta ("Faltan 2 personas", "Todo listo para sortear"), medidor y botón Sortear. Debajo, Participantes + Invitar como una sola pieza y, al lado, Bloqueos y wishlist.
- **Crear grupo**: cuatro pasos numerados y vista previa en vivo de la invitación (boleto) a la derecha; en móvil, antes del botón.
- **Anchos**: `--app-max` 64rem, 72rem desde 90rem de viewport.
- **Cabecera de la landing:** arriba del todo es amarilla (parte del cartel); en cuanto bajas 12px, `app.js` añade `.is-scrolled` y pasa a la barra de tinta fija del resto de la app. Sin JS se queda amarilla y no fija.

## Emails

Todos los emails (cuenta y juego) salen de `QuienEsMiAmigoInvisible.Mail.compose/2` en HTML + texto plano con el mismo contenido:

- Arriba, el logo: el sello (`priv/static/images/email-logo.png`, rasterizado del favicon, porque los clientes no pintan SVG) y "¿QUIÉN ES TU AMIGO INVISIBLE?", con la palabra ya destapada porque en un email no hay hover.
- Cartel amarillo con titular en Archivo Black, texto, boleto de tinta opcional (datos del grupo o el tachón ●●●● para el secreto) y botón de tinta. Debajo, enlace de respaldo, letra pequeña y pie con "by Akorda".
- Tablas y estilos en línea para Gmail y Outlook. Las fuentes se cargan con `@font-face` desde el propio dominio (Plug.Static envía CORS). Archivo Black se declara para el rango de pesos 400–900: así los titulares piden 900 sin negrita falsa y, donde no carga la fuente, la alternativa sigue siendo gruesa.
- El secreto no viaja por email: el boleto de "¡Sorteo hecho!" enseña el tachón y remite a la app. Los textos nunca incluyen datos de terceros (lo comprueban los tests sobre `text_body`).
- Remitente: `MAIL_FROM` con el nombre "Quien es mi amigo invisible" (el de siempre). Los emails de cuenta dejaron de salir de `contact@example.com`.
