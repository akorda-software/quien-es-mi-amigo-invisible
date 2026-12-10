defmodule QuienEsMiAmigoInvisibleWeb.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use QuienEsMiAmigoInvisibleWeb, :html

  alias QuienEsMiAmigoInvisibleWeb.Locale

  embed_templates "layouts/*"

  @doc """
  Renders your app layout.

  This function is typically invoked from every template,
  and it often contains your application menu, sidebar,
  or similar.

  ## Examples

      <Layouts.app flash={@flash}>
        <h1>Content</h1>
      </Layouts.app>

  """
  attr :flash, :map, required: true, doc: "the map of flash messages"

  attr :current_scope, :map,
    default: nil,
    doc: "the current [scope](https://phoenix.hexdocs.pm/scopes.html)"

  slot :inner_block, required: true

  def app(assigns) do
    ~H"""
    <div class="app-shell" data-signed-in={not is_nil(@current_scope)}>
      <main class="app-shell__main">
        {render_slot(@inner_block)}
      </main>

      <.flash_group flash={@flash} />
      <%!-- Visibilidad de la pestaña para no enviar push si se está viendo
           (InboxNotifier). Solo con sesión, que es cuando está enganchado. --%>
      <div :if={@current_scope} id="inbox-visibility" phx-hook="InboxVisibility" hidden></div>
    </div>
    """
  end

  @doc """
  Toast de mensaje nuevo (flash `:chat`, lo pone `InboxNotifier`): quién
  escribe, en qué grupo y un avance del texto, con enlace al chat. Se
  cierra solo a los pocos segundos (hook `AutoDismiss`, pausa con hover).
  """
  attr :flash, :map, required: true

  def chat_toast(assigns) do
    ~H"""
    <div
      :if={chat = Phoenix.Flash.get(@flash, :chat)}
      id="flash-chat"
      role="status"
      class="toast toast-top toast-end z-50"
      phx-hook="AutoDismiss"
      data-dismiss-after="8000"
      data-dismiss={JS.push("lv:clear-flash", value: %{key: "chat"}) |> hide("#flash-chat")}
    >
      <div class="alert alert-chat w-full sm:w-96">
        <span class="alert-chat__icon" aria-hidden="true">
          <.icon name="hero-chat-bubble-left-ellipsis-solid" class="size-5" />
        </span>
        <.link
          navigate={~p"/conversations/#{chat["conversation_id"]}"}
          class="alert-chat__body"
          id="flash-chat-open"
        >
          <span class="alert-chat__title">
            {gettext("Nuevo mensaje")} · {chat["who"]}
          </span>
          <span class="alert-chat__group">{chat["group"]}</span>
          <span class="alert-chat__preview">{chat["body"]}</span>
        </.link>
        <button
          type="button"
          class="group self-start cursor-pointer"
          aria-label={gettext("Cerrar")}
          id="flash-chat-close"
          phx-click={JS.push("lv:clear-flash", value: %{key: "chat"}) |> hide("#flash-chat")}
        >
          <.icon
            name="hero-x-mark"
            class="size-5 opacity-50 transition-[opacity,rotate] duration-200 group-hover:opacity-90 group-hover:rotate-90"
          />
        </button>
      </div>
    </div>
    """
  end

  @doc false
  # Contador de la cabecera: "99+" a partir de cien.
  def badge_count(count) when is_integer(count) and count > 99, do: "99+"
  def badge_count(count) when is_integer(count) and count > 0, do: Integer.to_string(count)
  def badge_count(_count), do: ""

  @doc """
  Selector de idioma: enlaza a la misma ruta en el dominio del otro
  idioma (`/locale/switch` gestiona el salto y arrastra la sesión con un
  handoff firmado si la hay). La etiqueta va siempre en el idioma de
  destino ("English" en la web española, "Español" en la inglesa), así
  que no requiere traducción.
  """
  attr :locale, :string, required: true, doc: "locale de la página actual"

  attr :current_path, :string,
    default: nil,
    doc:
      "ruta de la petición HTTP (el plug `Locale` la asigna). En navegaciones " <>
        "LiveView el layout raíz no se repinta, así que app.js la actualiza al pulsar"

  attr :class, :string, default: nil
  attr :id, :string, default: nil
  attr :icon, :string, default: nil, doc: "icono opcional delante (menú de usuario)"

  def language_switch(assigns) do
    ~H"""
    <.link
      id={@id}
      href={~p"/locale/switch?#{%{to: Locale.other_locale(@locale), redirect: @current_path || "/"}}"}
      class={@class}
      data-locale-switch
    >
      <.icon :if={@icon} name={@icon} class="size-4" />
      <%= if @locale == "en" do %>
        Español
      <% else %>
        English
      <% end %>
    </.link>
    """
  end

  @doc """
  Logotipo: el regalo que espía (en su sello de tinta) + el nombre con
  INVISIBLE tachado por una franja de su mismo color. Al pasar el ratón
  se destapa la palabra, la tapa se levanta y los ojos miran; en pantallas
  sin hover (móvil) la palabra se ve directamente.
  """
  attr :id, :string, default: "site-logo"
  attr :locale, :string, default: "es", doc: "locale de la página (la marca cambia por dominio)"

  def logo(assigns) do
    ~H"""
    <a href="/" id={@id} class="logo" aria-label={gettext("Quién es mi amigo invisible, inicio")}>
      <span class="logo__tile"><.logo_mark /></span>
      <%!-- Mismo reparto que el logo de los emails (Mail.logo_lead/tail). --%>
      <span class="logo2" aria-hidden="true">
        <span class="logo2__lead">
          {if @locale == "en", do: "Who's my", else: "¿Quién es mi amigo"}
        </span>
        <span class="logo2__tail"><span class="logo2__bar">{if @locale == "en", do: "Secret Santa", else: "invisible"}</span>?</span>
      </span>
    </a>
    """
  end

  @doc """
  Símbolo: un regalo con la tapa entreabierta y dos ojos asomando desde
  dentro. Siempre amarillo sobre tinta (va dentro de `.logo__tile`).
  El favicon (`priv/static/images/logo.svg`) es el mismo dibujo.
  """
  attr :class, :string, default: "logo__mark"

  def logo_mark(assigns) do
    ~H"""
    <svg class={[@class, "mark"]} viewBox="0 0 40 40" aria-hidden="true">
      <g class="mark__eyes">
        <circle class="mk-eye" cx="21.8" cy="15.9" r="2.7" />
        <circle class="mk-eye" cx="28.3" cy="13.7" r="2.7" />
        <g class="mark__pupils">
          <circle class="mk-pupil" cx="21.1" cy="16.5" r="1.25" />
          <circle class="mk-pupil" cx="27.6" cy="14.3" r="1.25" />
        </g>
      </g>
      <rect class="mk-bg" x="6" y="19.6" width="28" height="16" rx="2" />
      <rect class="mk-fg" x="18" y="19.6" width="4" height="16" />
      <g class="mark__lid">
        <rect class="mk-bg" x="4" y="12.6" width="31.5" height="6.4" rx="1.6" />
        <rect class="mk-fg" x="17.8" y="12.6" width="4" height="6.4" />
        <path
          class="mk-bg"
          d="M19.8 12.8 C15.6 5.4 9.4 8.4 13.2 11.2 C15.4 12.8 17.8 12.9 19.8 12.8 Z"
        />
        <path
          class="mk-bg"
          d="M19.8 12.8 C24 5.4 30.2 8.4 26.4 11.2 C24.2 12.8 21.8 12.9 19.8 12.8 Z"
        />
      </g>
    </svg>
    """
  end

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />
      <.chat_toast flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        title={gettext("No hay conexión")}
        phx-disconnected={
          show(".phx-client-error #client-error")
          |> JS.remove_attribute("hidden", to: ".phx-client-error #client-error")
        }
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Reconectando")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title={gettext("Algo ha fallado")}
        phx-disconnected={
          show(".phx-server-error #server-error")
          |> JS.remove_attribute("hidden", to: ".phx-server-error #server-error")
        }
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Reconectando")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end
end
