defmodule QuienEsMiAmigoInvisibleWeb.InboxBeaconLive do
  @moduledoc """
  LiveView mínimo e invisible para las páginas estáticas (la landing):
  con sesión iniciada trae el contador de chats en vivo y el toast de
  mensaje nuevo, igual que cualquier pantalla LiveView (`InboxNotifier`).

  Solo se incrusta con sesión (`live_render/3` en la plantilla), así que
  los visitantes anónimos y los buscadores reciben la página estática de
  siempre, sin conexión permanente con el servidor.
  """

  use QuienEsMiAmigoInvisibleWeb, :live_view

  on_mount {QuienEsMiAmigoInvisibleWeb.Locale, :set_locale}
  on_mount {QuienEsMiAmigoInvisibleWeb.UserAuth, :mount_current_scope}
  on_mount QuienEsMiAmigoInvisibleWeb.InboxNotifier

  @impl true
  def render(assigns) do
    ~H"""
    <div id="inbox-beacon-root">
      <Layouts.chat_toast flash={@flash} />
      <div
        :if={@current_scope}
        id="inbox-visibility-beacon"
        phx-hook="InboxVisibility"
        hidden
      >
      </div>
    </div>
    """
  end

  @impl true
  def mount(_params, _session, socket), do: {:ok, socket}
end
