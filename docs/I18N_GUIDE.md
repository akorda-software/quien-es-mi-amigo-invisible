# Guía de extracción Gettext (es → en)

La app está en español y el español es el **idioma fuente**: los msgid de
Gettext son las cadenas españolas tal cual. `en/LC_MESSAGES/*.po` lleva
las traducciones al inglés. Con `default_locale: "es"`, en español
Gettext devuelve el propio msgid (no hace falta `es.po`).

## Reglas

1. **Cuerpo de etiquetas HEEx** (`.heex` y `~H`): sustituye el texto por
   `{gettext("Texto exacto")}`. Ejemplo real de
   `components/layouts/root.html.heex`:

   ```heex
   <.link href="/dashboard" id="nav-groups" class="site-nav__link">{gettext("Mis grupos")}</.link>
   ```

2. **Atributos**: `aria-label={gettext("…")}`, `placeholder={gettext("…")}`,
   `title={gettext("…")}`.

3. **Interpolaciones**: convierte `#{expr}` en binding de gettext:

   ```elixir
   # antes
   put_flash(:info, "Hemos enviado un email a #{user.email} para confirmar tu cuenta.")
   # después
   put_flash(:info, gettext("Hemos enviado un email a %{email} para confirmar tu cuenta.", email: user.email))
   ```

4. **Texto con etiquetas anidadas** (`<strong>`, `<br/>`…): envuelve cada
   nodo de texto por separado, sin intentar meter HTML en el msgid:

   ```heex
   <p>{gettext("Guarda el")} <strong>{gettext("secreto")}</strong>{gettext("y sortea")}</p>
   ```

   Si el etiquetado es puramente visual dentro de una palabra o frase
   corta (una palabra resaltada), esta partición es aceptable. NO
   reescribas la estructura visual.

5. **Plurales**: `ngettext("Un mensaje", "%{count} mensajes", n)`.

6. **Nada de**: comentarios (`#`, `<%!-- --%>`), moduledoc/@doc, clases
   CSS, ids DOM, rutas, `phx-*`, nombres propios de producto (Akorda),
   direcciones de email, valores técnicos/átomos.

7. **NO envuelvas** los `message:` de validaciones de changeset
   (`validate_required(..., message: "no puede estar vacío")`): esos
   msgid se traducen en runtime vía `translate_error` con el dominio
   "errors". Déjalos como están.

8. **No cambies** el texto: el msgid debe ser EXACTAMENTE la cadena
   actual (mismos acentos, signos, espacios). Solo se añade el wrapper.

9. Textos que son valores dinámicos del dominio (nombres de grupo,
   emails de usuario, `display_name`) NUNCA se envuelven.

10. Si un archivo no tiene cadenas traducibles, no lo toques.

## Verificación

Después de editar: `mix compile --warnings-as-errors` debe pasar sin
errores ni warnings. NO ejecutes `mix test` (se lanza en paralelo; la
suite completa se corre al final). No crees ni edites ficheros `.po`/
`.pot` (se generan después con `mix gettext.extract`).
