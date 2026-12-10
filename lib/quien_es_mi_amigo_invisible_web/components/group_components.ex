defmodule QuienEsMiAmigoInvisibleWeb.GroupComponents do
  @moduledoc """
  Componentes compartidos de la UI de grupos: selector de modalidad,
  insignias de estado/modalidad, fichas de color y estados vacíos.

  Los colores usan exclusivamente los tokens de `docs/DESIGN.md`
  expuestos por Tailwind (`bg-clay-deep`, `text-forest-deep`, ...).
  """

  use QuienEsMiAmigoInvisibleWeb, :html

  alias Phoenix.HTML.FormField

  @doc """
  Selector de modalidad con radios nativos, explicación y ejemplo de
  colores (SPEC 12). El componente `.input` de core no soporta radios,
  así que este componente los escribe de forma nativa.
  """
  attr :field, FormField, required: true
  attr :id, :string, default: "mode-picker"

  def mode_picker(assigns) do
    ~H"""
    <fieldset id={@id} class="form-grid">
      <legend class="label">
        {gettext("Modalidad del juego")}
        <span class="font-normal text-ink-soft">{gettext("(no se puede cambiar luego)")}</span>
      </legend>

      <div class="grid gap-3 sm:grid-cols-2">
        <label for={"#{@field.id}-clasica"} class="mode-choice mode-choice--clasica">
          <input
            type="radio"
            id={"#{@field.id}-clasica"}
            name={@field.name}
            value="clasica"
            checked={@field.value in [nil, "clasica"]}
            class="sr-only"
          />
          <span class="mode-choice__check" aria-hidden="true">
            <.icon name="hero-check" class="size-4" />
          </span>
          <span class="gift-tag gift-tag--sm" aria-hidden="true">{gettext("Para: Noa")}</span>
          <span class="mode-choice__title">{gettext("Clásica")}</span>
          <span class="mode-choice__body">
            {gettext("Cada persona sabe")} <strong>{gettext("a quién regala")}</strong>{gettext(
              ", pero no quién le regala a ella. El regalo lleva el nombre del destinatario."
            )}
          </span>
        </label>

        <label for={"#{@field.id}-ciega"} class="mode-choice mode-choice--ciega">
          <input
            type="radio"
            id={"#{@field.id}-ciega"}
            name={@field.name}
            value="ciega"
            checked={@field.value == "ciega"}
            class="sr-only"
          />
          <span class="mode-choice__check" aria-hidden="true">
            <.icon name="hero-check" class="size-4" />
          </span>
          <span class="color-dots color-dots--sm" aria-hidden="true">
            <span></span><span></span><span></span><span>?</span>
          </span>
          <span class="mode-choice__title">{gettext("Ciega por colores")}</span>
          <span class="mode-choice__body">
            {gettext("Nadie sabe a quién regala. Cada persona recibe un")}
            <strong>{gettext("color secreto")}</strong>
            {gettext("y el regalo se etiqueta con el color destino.")}
          </span>
          <span class="cluster gap-2 pt-1">
            <.color_chip label={gettext("Rojo 🔥")} />
            <.color_chip label={gettext("Azul 🌊")} />
            <.color_chip label={gettext("Verde 💚")} />
          </span>
        </label>
      </div>

      <p :for={error <- @field.errors} class="mt-1.5 flex gap-2 items-center text-sm text-error">
        <.icon name="hero-exclamation-circle" class="size-5" />
        {error}
      </p>
    </fieldset>
    """
  end

  @doc """
  Insignia de modalidad (clásica / ciega por colores).
  """
  attr :mode, :string, required: true

  def mode_badge(assigns) do
    ~H"""
    <span class={[
      "badge gap-1.5",
      @mode == "clasica" && "bg-forest-soft text-forest-deep",
      @mode == "ciega" && "bg-clay-soft text-clay-deep"
    ]}>
      <.icon :if={@mode == "clasica"} name="hero-gift" class="size-3.5" />
      <.icon :if={@mode == "ciega"} name="hero-eye-slash" class="size-3.5" />
      {mode_label(@mode)}
    </span>
    """
  end

  @doc """
  Insignia de estado del grupo (invitando/sorteado/cancelado + archivado).
  """
  attr :status, :string, required: true
  attr :archived?, :boolean, default: false

  def status_badge(assigns) do
    ~H"""
    <span class="cluster gap-1.5">
      <span
        :if={@archived?}
        class="badge badge-warning"
        data-role="archived-badge"
      >
        {gettext("Archivado")}
      </span>
      <span class={[
        "badge",
        @status == "invitando" && "bg-paper-deep text-ink",
        @status == "sorteado" && "bg-forest-soft text-forest-deep",
        @status == "cancelado" && "bg-clay-soft text-clay-deep"
      ]}>
        {status_label(@status)}
      </span>
    </span>
    """
  end

  @doc """
  Ficha de color secreto: el emoji es el color, sobre tokens de papel.
  """
  attr :label, :string, required: true
  attr :size, :string, default: "sm", values: ~w(sm lg)
  attr :id, :string, default: nil
  attr :class, :any, default: nil

  def color_chip(assigns) do
    {name, emoji} = split_color(assigns.label)

    assigns =
      assign(assigns, name: name, emoji: emoji)
      |> assign(
        :size_class,
        case assigns.size do
          "sm" -> "text-xs px-2.5 py-1"
          "lg" -> "text-base px-3.5 py-1.5"
        end
      )

    ~H"""
    <span
      id={@id}
      class={[
        "badge gap-1.5 bg-paper-deep text-ink font-semibold",
        @size_class,
        @class
      ]}
    >
      <span aria-hidden="true" class={[@size == "lg" && "text-2xl leading-none"]}>
        {@emoji}
      </span>
      <span :if={@name != ""}>{@name}</span>
    </span>
    """
  end

  @doc """
  Color destino en grande, en bloque de tinta, para el cartel
  "A quién regalas" de la modalidad ciega. Con `variant="inline"` se funde
  en el titular que lo contiene (hereda tamaño, sin bloque ni sello).
  """
  attr :label, :string, required: true
  attr :variant, :string, default: "block", values: ~w(block inline)

  def color_token(assigns) do
    {name, emoji} = split_color(assigns.label)
    assigns = assign(assigns, name: name, emoji: emoji)

    ~H"""
    <span class={["color-token", @variant == "inline" && "color-token--inline"]}>
      <span :if={@emoji != ""} class="color-token__emoji" aria-hidden="true">{@emoji}</span>
      <span>{if @name != "", do: @name, else: @label}</span>
    </span>
    """
  end

  @doc """
  Píldoras de presupuesto y entrega de un grupo (o de su DTO), si están
  activadas. No pinta nada cuando ninguno de los dos opcionales aplica.
  """
  attr :group, :map, required: true

  def group_meta(assigns) do
    ~H"""
    <div :if={@group.budget_enabled or @group.date_enabled} class="meta-row">
      <span :if={@group.budget_enabled} class="meta-pill">
        <.icon name="hero-banknotes" class="size-4" /> {gettext("Presupuesto")}
        <strong>{@group.budget_amount} {@group.budget_currency}</strong>
      </span>
      <span :if={@group.date_enabled} class="meta-pill">
        <.icon name="hero-calendar-days" class="size-4" /> {gettext("Entrega")}
        <strong>{format_date(@group.exchange_date)}</strong>
      </span>
      <span :if={@group.date_enabled and @group.exchange_place} class="meta-pill meta-pill--place">
        <.icon name="hero-map-pin" class="size-4 shrink-0" />
        <span>{@group.exchange_place}</span>
      </span>
    </div>
    """
  end

  @doc """
  Clase para titulares de cartel cuyo texto (nombre de grupo o persona,
  hasta 60 caracteres) no cabe con el cuerpo grande: `"is-long"` a partir
  de `limit` caracteres, `nil` si cabe.
  """
  def fit_class(text, limit \\ 24)

  def fit_class(text, limit) when is_binary(text),
    do: if(String.length(text) > limit, do: "is-long")

  def fit_class(_text, _limit), do: nil

  @doc """
  Estado vacío amable: sello amarillo, titular de cartel y siguiente paso.
  """
  attr :id, :string, required: true
  attr :icon, :string, default: "hero-gift"
  attr :title, :string, default: nil
  slot :inner_block, required: true
  slot :actions

  def empty_state(assigns) do
    ~H"""
    <div id={@id} class="empty-poster" data-role="empty-state">
      <span class="empty-poster__mark" aria-hidden="true">
        <.icon name={@icon} class="size-8" />
      </span>
      <h3 :if={@title} class="empty-poster__title">{@title}</h3>
      <p>{render_slot(@inner_block)}</p>
      <div :if={@actions != []} class="cluster justify-center">{render_slot(@actions)}</div>
    </div>
    """
  end

  @doc """
  Título de un chat de la bandeja o de la conversación, con las reglas de
  anonimato: "Regalas a Marta", "Regalas a" + color, o "Tu amigo
  invisible". Recibe un DTO con `side`, `peer_name` y `peer_color`.
  """
  attr :chat, :map, required: true

  def chat_title(assigns) do
    ~H"""
    <%= cond do %>
      <% @chat.side == :receiving -> %>
        {gettext("Tu amigo invisible")}
      <% is_binary(@chat.peer_name) -> %>
        {gettext("Regalas a")} {@chat.peer_name}
      <% is_binary(@chat.peer_color) -> %>
        {gettext("Regalas a")} <.color_token label={@chat.peer_color} variant="inline" />
      <% true -> %>
        {gettext("A quien regalabas")}
    <% end %>
    """
  end

  @doc "Papel en el chat: a quién regalas o quién te regala."
  def chat_role_label(:giving), do: gettext("A quién regalas")
  def chat_role_label(:receiving), do: gettext("Quién te regala")

  @doc """
  Quién es la otra persona de un chat, en texto plano (avisos/toasts).
  """
  def chat_peer_text(%{side: :receiving}), do: gettext("Tu amigo invisible")
  def chat_peer_text(%{side: :giving, peer_name: name}) when is_binary(name), do: name

  def chat_peer_text(%{side: :giving, peer_color: color}) when is_binary(color),
    do: gettext("A quien regalas (%{color})", color: color)

  def chat_peer_text(_chat), do: gettext("A quien regalabas")

  @doc """
  Billete de una invitación pendiente (panel y enlace directo al grupo):
  grupo, modalidad, quién invita, bienvenida, presupuesto y entrega.
  El texto de presentación y los botones van en los slots.
  """
  attr :id, :string, required: true
  attr :invitation, :map, required: true, doc: "invitación de `Groups.list_dashboard/1`"
  attr :heading, :string, default: "h3", values: ~w(h1 h2 h3)
  attr :rest, :global
  slot :inner_block, required: true, doc: "presentación bajo el título"
  slot :actions, required: true

  def invitation_ticket(assigns) do
    ~H"""
    <article id={@id} class="ticket" {@rest}>
      <div class="cluster justify-between items-start gap-3">
        <.dynamic_tag tag_name={@heading} class="ticket__title">
          {@invitation.group_name}
        </.dynamic_tag>
        <.mode_badge mode={@invitation.mode} />
      </div>

      <p class="ticket__body">
        <strong :if={@invitation.creator_name}>{@invitation.creator_name}</strong>
        {render_slot(@inner_block)}
      </p>

      <p :if={@invitation.welcome_message} class="ticket__quote">
        “{@invitation.welcome_message}”
      </p>

      <div :if={@invitation.budget_enabled or @invitation.date_enabled} class="ticket__meta">
        <span :if={@invitation.budget_enabled}>
          <.icon name="hero-banknotes" class="size-4" />
          {gettext("Presupuesto:")} {@invitation.budget_amount} {@invitation.budget_currency}
        </span>
        <span :if={@invitation.date_enabled}>
          <.icon name="hero-calendar-days" class="size-4" />
          {gettext("Entrega:")} {format_date(@invitation.exchange_date)}
          <span :if={@invitation.exchange_place}>· {@invitation.exchange_place}</span>
        </span>
      </div>

      <div class="ticket__actions">
        {render_slot(@actions)}
      </div>
    </article>
    """
  end

  @doc """
  Extracto de un mensaje para avisos (toast, notificación del navegador):
  como mucho `max` caracteres, con "…" si se corta.
  """
  def chat_preview(body, max) when is_binary(body) and is_integer(max) do
    if String.length(body) > max, do: String.slice(body, 0, max) <> "…", else: body
  end

  @doc """
  Formatea una fecha en español largo (ej. "24 dic 2026").
  """
  def format_date(%Date{} = date) do
    "#{date.day} #{month_abbr(date.month)} #{date.year}"
  end

  def format_date(nil), do: nil

  @doc """
  Formatea la hora de un mensaje (HH:MM, en UTC). Es el texto de reserva
  de `local_time/1` hasta que el navegador lo pone en su zona horaria.
  """
  def format_time(%DateTime{} = datetime) do
    Calendar.strftime(datetime, "%H:%M")
  end

  @doc """
  Hora de un mensaje en la zona horaria de quien mira (el servidor solo
  sabe UTC): el hook `LocalTime` reescribe el texto en el navegador.

  `format`: `"time"` (HH:MM) o `"auto"` (hoy la hora; otro día la fecha
  corta).
  """
  attr :id, :string, required: true
  attr :at, DateTime, required: true
  attr :format, :string, default: "time", values: ~w(time auto)
  attr :class, :any, default: nil

  def local_time(assigns) do
    ~H"""
    <time
      id={@id}
      class={@class}
      datetime={DateTime.to_iso8601(@at)}
      data-format={@format}
      phx-hook="LocalTime"
    >
      {if @format == "time" or DateTime.to_date(@at) == Date.utc_today(),
        do: format_time(@at),
        else: format_date(DateTime.to_date(@at))}
    </time>
    """
  end

  @doc """
  Etiqueta humana de una modalidad.
  """
  def mode_label("clasica"), do: gettext("Clásica")
  def mode_label("ciega"), do: gettext("Ciega por colores")
  def mode_label(other) when is_binary(other), do: other

  @doc """
  Etiqueta humana de un estado de grupo.
  """
  def status_label("invitando"), do: gettext("Preparando")
  def status_label("sorteado"), do: gettext("Sorteado")
  def status_label("cancelado"), do: gettext("Cancelado")
  def status_label(other) when is_binary(other), do: other

  @doc """
  Motivo humano de por qué no se puede sortear (SPEC 6.1/6.3).
  """
  def draw_reason_label(:already_drawn), do: gettext("El sorteo ya se hizo.")
  def draw_reason_label(:group_cancelled), do: gettext("El grupo está cancelado.")

  def draw_reason_label(:min_members),
    do: gettext("Hacen falta al menos 3 miembros aceptados.")

  def draw_reason_label(:pending_invites), do: gettext("Todavía hay invitaciones pendientes.")

  def draw_reason_label(:draw_infeasible), do: gettext("Sorteo imposible con estos bloqueos.")

  def draw_reason_label(nil), do: gettext("El sorteo solo se puede hacer en fase de preparación.")

  def draw_reason_label(other) when is_atom(other) or is_binary(other) do
    gettext("Ahora no se puede sortear (%{reason}).", reason: other)
  end

  @doc """
  Resumen de errores de un changeset para un flash, traducidos e
  interpolados ("como mucho 80 caracteres", no "%{count}").
  """
  def changeset_flash(%Ecto.Changeset{} = changeset) do
    messages =
      changeset
      |> Ecto.Changeset.traverse_errors(
        &QuienEsMiAmigoInvisibleWeb.CoreComponents.translate_error/1
      )
      |> Enum.flat_map(fn {_field, msgs} -> msgs end)

    case messages do
      [] -> gettext("Revisa el formulario.")
      msgs -> gettext("Revisa el formulario: ") <> Enum.join(Enum.uniq(msgs), " · ")
    end
  end

  @doc """
  Mensaje humano amable para errores del dominio, sin revelar
  información de grupos ajenos.
  """
  def error_label(:not_found), do: gettext("Eso no existe o no te pertenece.")
  def error_label(:only_creator), do: gettext("Solo quien creó el grupo puede hacer eso.")

  def error_label(:cannot_invite),
    do: gettext("Solo quien coordina o tiene su permiso puede invitar.")

  def error_label(:grant_not_accepted),
    do: gettext("Solo los miembros aceptados pueden recibir permiso para invitar.")

  def error_label(:already_drawn), do: gettext("El sorteo ya se hizo: no se puede repetir.")
  def error_label(:group_cancelled), do: gettext("El grupo está cancelado.")
  def error_label(:group_archived), do: gettext("El grupo está archivado.")
  def error_label(:email_mismatch), do: gettext("Esa invitación es para otra cuenta.")
  def error_label(:invalid_status), do: gettext("Ya no se puede hacer eso.")

  def error_label(:creator_must_transfer),
    do: gettext("Quien creó el grupo no puede salir: transfiere el rol o cancela el grupo.")

  def error_label(:reciprocal_cycle),
    do:
      gettext(
        "No se puede: esa salida dejaría a dos personas regalándose mutuamente y no hay reparación posible sin repetir el sorteo."
      )

  def error_label(:confirm_two_left),
    do: gettext("Vais a quedar 2 y os regalaréis entre vosotros: confírmalo marcando la casilla.")

  def error_label(:min_members), do: gettext("Hacen falta al menos 3 miembros aceptados.")
  def error_label(:pending_invites), do: gettext("Todavía hay invitaciones pendientes.")
  def error_label(:draw_infeasible), do: gettext("Sorteo imposible con estos bloqueos.")
  def error_label(:member_limit_exceeded), do: gettext("El grupo llega al máximo de 50 miembros.")
  def error_label(:self_invite), do: gettext("No puedes invitarte a tu propio grupo.")
  def error_label(:self_exclusion), do: gettext("No puedes bloquear a una persona consigo misma.")
  def error_label(:no_emails), do: gettext("Escribe al menos un email.")
  def error_label(:not_member), do: gettext("No perteneces a ese grupo.")

  def error_label(:wishlist_disabled),
    do: gettext("Las wishlists no están activadas en este grupo.")

  def error_label(:wishlist_locked),
    do: gettext("La wishlist ya está cerrada (pasó la fecha de entrega).")

  def error_label(:conversation_closed), do: gettext("Esta conversación está cerrada.")

  def error_label(:expelled),
    do: gettext("Quien organiza te sacó de este grupo. Pídele que vuelva a invitarte.")

  def error_label(:invalid_id), do: gettext("Ese enlace no es válido.")

  def error_label(:target_not_accepted),
    do: gettext("Solo se puede transferir a un miembro aceptado.")

  def error_label(:already_creator), do: gettext("Esa persona ya coordina el grupo.")

  def error_label(:cannot_remove_creator),
    do: gettext("Quien creó el grupo no puede expulsarse a sí mismo.")

  def error_label(:leaver_not_found), do: gettext("Esa persona ya no está en el grupo.")
  def error_label(:too_few_participants), do: gettext("No quedarían suficientes participantes.")

  def error_label(other) when is_atom(other) or is_binary(other),
    do: gettext("No se ha podido hacer (%{reason}).", reason: other)

  defp month_abbr(1), do: gettext("ene")
  defp month_abbr(2), do: gettext("feb")
  defp month_abbr(3), do: gettext("mar")
  defp month_abbr(4), do: gettext("abr")
  defp month_abbr(5), do: gettext("may")
  defp month_abbr(6), do: gettext("jun")
  defp month_abbr(7), do: gettext("jul")
  defp month_abbr(8), do: gettext("ago")
  defp month_abbr(9), do: gettext("sep")
  defp month_abbr(10), do: gettext("oct")
  defp month_abbr(11), do: gettext("nov")
  defp month_abbr(12), do: gettext("dic")

  defp split_color(label) when is_binary(label) do
    parts = String.split(String.trim(label))
    {rest, last} = Enum.split(parts, -1)
    last = Enum.join(last, " ")

    if last != "" and String.match?(last, ~r/^[\p{Extended_Pictographic}\x{FE0F}\x{200D}]+$/u) do
      {Enum.join(rest, " "), last}
    else
      {Enum.join(parts, " "), ""}
    end
  end
end
