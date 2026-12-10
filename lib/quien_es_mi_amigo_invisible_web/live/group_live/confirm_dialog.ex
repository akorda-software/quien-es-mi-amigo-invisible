defmodule QuienEsMiAmigoInvisibleWeb.GroupLive.ConfirmDialog do
  @moduledoc """
  Diálogo de confirmación de las acciones delicadas del grupo (sortear,
  cancelar, salir, expulsar, transferir, archivar) y sus textos.

  Evento de servidor en dos pasos: overlay fijo para no desplazar el
  contenido; se cierra con el fondo, Escape o "Mejor no".

  Componentes de `QuienEsMiAmigoInvisibleWeb.GroupLive.Show`: reciben los
  DTOs autorizados de la vista y sus formularios; los eventos los atiende
  la propia LiveView.
  """

  use QuienEsMiAmigoInvisibleWeb, :html

  @doc "Diálogo de confirmación de `confirm.action`."
  attr :confirm, :map, required: true
  attr :view, :map, required: true

  def confirm_panel(assigns) do
    ~H"""
    <div
      id={"confirm-#{@confirm.action}-overlay"}
      class="modal-overlay"
      phx-window-keydown="dismiss-confirm"
      phx-key="escape"
    >
      <div class="modal-backdrop" phx-click="dismiss-confirm" aria-hidden="true"></div>
      <section
        id={"confirm-#{@confirm.action}"}
        class="modal-dialog surface stack"
        role="dialog"
        aria-modal="true"
        aria-labelledby={"confirm-#{@confirm.action}-title"}
        data-confirm-action={@confirm.action}
      >
        <h2 id={"confirm-#{@confirm.action}-title"} class="modal-title m-0">
          {confirm_title(@confirm.action, @view)}
        </h2>
        <p class="m-0 text-sm leading-relaxed">{confirm_body(@confirm, @view)}</p>

        <label
          :if={@confirm.needs_two_left}
          for="confirm-two-left"
          class="cluster gap-2 text-sm font-semibold"
        >
          <input
            type="checkbox"
            id="confirm-two-left"
            class="checkbox"
            phx-click="toggle-two-left"
            checked={@confirm.two_left}
          /> {gettext("Entiendo que quedaremos 2 personas y nos regalaremos entre nosotros")}
        </label>

        <div class="cluster">
          <button
            id="confirm-accept"
            phx-click={confirm_event(@confirm.action)}
            phx-value-membership-id={@confirm.target_id}
            class={[
              "btn button button--primary",
              if(@confirm.action in [:cancel_group, :expel, :leave],
                do: "btn-danger",
                else: "btn-primary"
              )
            ]}
            disabled={@confirm.needs_two_left and not @confirm.two_left}
          >
            {confirm_accept_label(@confirm.action, @view)}
          </button>
          <button
            id="confirm-dismiss"
            phx-click="dismiss-confirm"
            class="btn btn-ghost button button--ghost"
          >
            {gettext("Mejor no")}
          </button>
        </div>
      </section>
    </div>
    """
  end

  defp confirm_title(:expel, %{group: %{status: "sorteado"}}), do: gettext("¿Marcar el abandono?")

  defp confirm_title(action, _view)
       when action in [:draw, :cancel_group, :leave, :expel, :transfer, :archive],
       do: confirm_title(action)

  defp confirm_title(:draw), do: gettext("¿Hacer el sorteo?")
  defp confirm_title(:cancel_group), do: gettext("¿Cancelar el grupo?")
  defp confirm_title(:leave), do: gettext("¿Salir del grupo?")
  defp confirm_title(:expel), do: gettext("¿Expulsar a esta persona?")
  defp confirm_title(:transfer), do: gettext("¿Transferir la coordinación?")
  defp confirm_title(:archive), do: gettext("¿Archivar el grupo?")

  defp confirm_body(%{action: :draw}, _view) do
    gettext(
      "El sorteo es irreversible: no se puede deshacer ni repetir. Se crearán los chats anónimos y cada persona verá solo lo suyo."
    )
  end

  defp confirm_body(%{action: :cancel_group}, view) do
    gettext(
      "Las invitaciones pendientes caducarán y el grupo desaparecerá. Es para siempre: “%{name}” no se podrá recuperar.",
      name: view.group.name
    )
  end

  defp confirm_body(%{action: :leave}, %{group: %{status: "sorteado"}}) do
    gettext(
      "Si te vas ahora, quien te regalaba pasará a regalar a quien regalabas tú (reparación de cadena). Perderás el acceso a los chats de este grupo."
    )
  end

  defp confirm_body(%{action: :leave}, _view) do
    gettext(
      "Saldrás del grupo y dejarás de verlo en tu panel. Quien coordina puede volver a invitarte más adelante."
    )
  end

  defp confirm_body(%{action: :expel}, view) do
    if view.group.status == "sorteado" do
      gettext("Se remendará la cadena igual que con un abandono y perderá el acceso a los chats.")
    else
      gettext("Dejará de estar en el grupo y podrá ser invitado de nuevo más adelante.")
    end
  end

  defp confirm_body(%{action: :transfer}, _view) do
    gettext(
      "Esa persona pasará a coordinar el grupo (invitar, bloqueos, sorteo). Tú dejarás de tener esos poderes."
    )
  end

  defp confirm_body(%{action: :archive}, _view) do
    gettext(
      "El grupo se oculta del panel principal pero los chats quedarán visibles en modo lectura. No hay manera de deshacerlo."
    )
  end

  defp confirm_accept_label(:expel, %{group: %{status: "sorteado"}}),
    do: gettext("Sí, marcar abandono")

  defp confirm_accept_label(action, _view)
       when action in [:draw, :cancel_group, :leave, :expel, :transfer, :archive],
       do: confirm_accept_label(action)

  defp confirm_accept_label(:draw), do: gettext("Sí, sortear")
  defp confirm_accept_label(:cancel_group), do: gettext("Sí, cancelar el grupo")
  defp confirm_accept_label(:leave), do: gettext("Sí, salir")
  defp confirm_accept_label(:expel), do: gettext("Sí, expulsar")
  defp confirm_accept_label(:transfer), do: gettext("Sí, transferir")
  defp confirm_accept_label(:archive), do: gettext("Sí, archivar")

  defp confirm_event(:cancel_group), do: "cancel-group-confirm"

  defp confirm_event(action) when is_atom(action), do: "#{action}-confirm"
end
