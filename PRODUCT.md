# Product

<!-- impeccable:product-schema 1 -->

## Platform

web

## Users

Persona principal: quien organiza el Amigo Invisible (familia, amigos o trabajo) y llega para montar el sorteo sin líos. Persona secundaria: quien recibe una invitación y necesita entender cómo se juega y qué verá. La landing habla a los dos y prioriza organizar.

## Product Purpose

Crear un grupo de Amigo Invisible, invitar por email, bloquear combinaciones, sortear y hablar por chat anónimo para acertar el regalo sin romper la sorpresa. Éxito: el organizador tiene el grupo sorteado y cada participante sabe qué hacer sin filtrar el secreto.

## Positioning

Dos modalidades fijas (clásica: sabes a quién regalas; ciega por colores: nadie sabe a quién regala) más chat anónimo bidireccional y bloqueos direccionales del creador. No es un sorteo en un Excel ni un grupo de WhatsApp: el secreto se sostiene después del sorteo.

## Operating Context

Se usa en el móvil, a menudo desde un enlace de email, en conversaciones de familia o de oficina. El organizador invita, espera aceptaciones y sortea. Después cada persona habla en secreto con quien le tocó y con quien le regala. Idioma de la app: español. Sin app nativa en V1.

## Capabilities and Constraints

- Cuentas email/contraseña y Google; un email = una cuenta.
- Grupos con modalidad fija, invitaciones, bloqueos, sorteo irreversible, reparación de cadena, chats de texto, emails transaccionales.
- V1 no incluye: re-sorteo total, adjuntos, pagos, PWA, i18n, modo oscuro dedicado, admin.
- Phoenix LiveView, Tailwind v4, sin daisyUI, un solo bundle JS/CSS.
- Tono confirmado: cálido y cercano, como explicarlo por WhatsApp a la familia. Claro y simple.

## Brand Commitments

Nombre: Quién es mi amigo invisible. Voz cálida y cercana. Mundo visual nuevo: no preservar la paleta crema/terracota/bosque actual. No fabricar pruebas sociales.

## Evidence on Hand

Producto funcional en local. Copy actual de landing en `lib/quien_es_mi_amigo_invisible_web/controllers/page_html/home.html.heex`. Spec en `docs/SPEC.md`. No hay testimonios, métricas, clientes ni capturas de marketing reales: no inventarlos.

## Product Principles

1. El secreto es el producto: la UI nunca filtra nombres, colores ni wishlists a quien no corresponde.
2. Primero se entiende, después se actúa: copy corto, un paso claro.
3. Hablar como en casa, no como un SaaS.
4. El organizador arranca; el participante no se pierde.
5. No afirmar lo que no se puede demostrar.
