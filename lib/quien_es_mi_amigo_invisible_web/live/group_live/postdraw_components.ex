defmodule QuienEsMiAmigoInvisibleWeb.GroupLive.PostdrawComponents do
  @moduledoc """
  Fase `sorteado` de la vista del grupo: los dos chats, historial,
  color propio, administración o acciones de miembro y wishlist.

  Componentes de `QuienEsMiAmigoInvisibleWeb.GroupLive.Show`: reciben los
  DTOs autorizados de la vista y sus formularios; los eventos los atiende
  la propia LiveView.
  """

  use QuienEsMiAmigoInvisibleWeb, :html

  alias QuienEsMiAmigoInvisible.Groups.Draw
  alias QuienEsMiAmigoInvisibleWeb.GroupComponents, as: GC
  import QuienEsMiAmigoInvisibleWeb.GroupLive.MemberComponents
  import QuienEsMiAmigoInvisibleWeb.GroupLive.ConfirmDialog

  @doc "Vista del grupo ya sorteado (o archivado)."
  attr :view, :map, required: true
  attr :confirm, :map, default: nil
  attr :streams, :any, required: true
  attr :transfer_form, Phoenix.HTML.Form, required: true
  attr :wishlist_form, Phoenix.HTML.Form, required: true

  def postdraw(assigns) do
    ~H"""
    <div class="stack-lg">
      <section
        :if={@view.group.archived?}
        class="alert alert-info"
        id="archived-banner"
        role="status"
      >
        <.icon name="hero-archive-box" class="size-5" />
        <div>
          <p class="m-0 font-semibold">{gettext("Grupo archivado")}</p>
          <p class="m-0 text-sm">
            {gettext("Los chats siguen visibles en modo lectura, como recuerdo.")}
          </p>
        </div>
      </section>

      <div id="conversations" class="grid gap-4 sm:grid-cols-2">
        <.conversation_card view={@view} side={:giving} />
        <.conversation_card view={@view} side={:receiving} />
      </div>

      <div class="grid grid-cols-1 gap-6 lg:grid-cols-[minmax(0,1.2fr)_minmax(0,1fr)] items-start">
        <.roster_card view={@view} confirm={@confirm} streams={@streams} />

        <div class="stack-lg">
          <.own_color_card :if={@view.group.mode == "ciega"} view={@view} />
          <.creator_admin_card :if={@view.group.created_by_me?} view={@view} form={@transfer_form} />
          <.member_actions_card :if={not @view.group.created_by_me?} view={@view} />
          <.confirm_panel :if={@confirm} confirm={@confirm} view={@view} />
        </div>
      </div>

      <.wishlist_card view={@view} form={@wishlist_form} />
    </div>
    """
  end

  defp conversation_card(assigns) do
    conversation =
      Enum.find(assigns.view.conversations, &(&1.side == assigns.side and &1.status == "active")) ||
        :none

    side_id = (assigns.side == :giving && "giving") || "receiving"

    # Modalidad ciega: la tarjeta de "A quién regalas" se pinta del color
    # que toca regalar (y vuelve al amarillo al taparla).
    tint =
      with :giving <- assigns.side,
           "ciega" <- assigns.view.group.mode,
           %{label: label} <- conversation,
           hex when is_binary(hex) <- Draw.color_hex(label) do
        fg = if Draw.light_color?(hex), do: "var(--ink-block)", else: "#fff"
        "--gift-bg: #{hex}; --gift-fg: #{fg};"
      else
        _ -> nil
      end

    assigns = assign(assigns, conversation: conversation, side_id: side_id, tint: tint)

    ~H"""
    <article
      id={"conversation-#{@side_id}"}
      class={[
        "reveal-card",
        @conversation == :none && "reveal-card--empty",
        @conversation != :none && "reveal-card--#{@side_id}",
        @tint && "reveal-card--tinted"
      ]}
      style={@tint}
    >
      <%= if @conversation == :none do %>
        <h2 class="reveal-card__heading">
          {if @side == :giving, do: gettext("A quién regalas"), else: gettext("Quién te regala")}
        </h2>
        <p class="reveal-card__note text-ink-soft">
          {gettext("Sin conversación activa ahora mismo.")}
        </p>
      <% else %>
        <h2 class="reveal-card__heading">
          <%= if @side == :giving do %>
            {gettext("A quién regalas")}
          <% else %>
            {gettext("Quién te regala")}
          <% end %>
        </h2>

        <%= if @side == :giving do %>
          <%= if @view.group.mode == "ciega" do %>
            <GC.color_token label={@conversation.label} />
            <p class="reveal-card__note">
              {gettext("Etiqueta el regalo con este color. No sabes quién es: ese es el juego.")}
            </p>
          <% else %>
            <p class={["reveal-name", GC.fit_class(@conversation.label, 16)]} id="giving-name">
              {@conversation.label}
            </p>
            <p class="reveal-card__note">
              {gettext("El regalo lleva su nombre. Pide pistas por el chat.")}
            </p>
          <% end %>
        <% else %>
          <p class="reveal-redacted" aria-hidden="true">
            <span :for={i <- 0..3} style={"--i: #{i}"}>●</span>
          </p>
          <p class="reveal-card__note">
            <span class="font-bold">{gettext("Tu amigo invisible.")}</span>
            <%= if @view.group.mode == "ciega" do %>
              {gettext(
                "No sabrás quién es: pide pistas por el chat y usa tu color para recoger tu regalo."
              )}
            <% else %>
              {gettext(
                "No sabrás quién es hasta el día del intercambio. Suéltale pistas por el chat."
              )}
            <% end %>
          </p>
        <% end %>

        <div class="reveal-card__foot">
          <.link
            navigate={~p"/conversations/#{@conversation.id}"}
            class="btn btn-primary btn-ink button button--primary"
            id={"open-#{@side}"}
          >
            <.icon name="hero-chat-bubble-left-ellipsis" class="size-4" /> {gettext("Abrir chat")}
          </.link>
          <button
            :if={@side == :giving}
            type="button"
            class="cover-toggle"
            phx-click={JS.toggle_class("is-covered", to: "#conversation-#{@side_id}")}
            aria-controls={"conversation-#{@side_id}"}
          >
            <.icon name="hero-eye-slash" class="size-4" />
            <span class="cover-toggle__hide">{gettext("Tapar")}</span>
            <span class="cover-toggle__show">{gettext("Destapar")}</span>
          </button>
        </div>
      <% end %>
    </article>
    """
  end

  defp own_color_card(assigns) do
    ~H"""
    <section class="surface stack items-start" id="own-color-card">
      <h2 class="section-heading">{gettext("Tu color secreto")}</h2>
      <div class="cluster own-color-chip">
        <GC.color_chip label={@view.me.secret_color} size="lg" id="own-color" />
      </div>
      <p class="m-0 text-sm leading-relaxed text-ink-soft">
        {gettext(
          "El día de la entrega, recoge el regalo etiquetado con tu color. No se lo digas a nadie: es tu identidad en este grupo."
        )}
      </p>
    </section>
    """
  end

  defp creator_admin_card(assigns) do
    ~H"""
    <section class="surface stack" id="creator-admin">
      <h2 class="section-heading">{gettext("Coordinación")}</h2>

      <.form for={@form} id="transfer-form" phx-submit="transfer" class="form-grid">
        <.input
          field={@form[:to_membership_id]}
          type="select"
          label={gettext("Transferir la corona a…")}
          options={transfer_options(@view)}
          prompt={gettext("Elige un miembro")}
        />
        <div>
          <button type="submit" class="btn button" phx-disable-with="...">
            <.icon name="hero-arrow-path-rounded-square" class="size-4" /> {gettext("Transferir")}
          </button>
        </div>
      </.form>
      <p class="m-0 text-xs leading-relaxed text-ink-soft">
        {gettext(
          "Si quieres salir del grupo, primero transfiere la coordinación a otra persona. Transferir no se puede deshacer."
        )}
      </p>

      <div :if={not @view.group.archived?} class="cluster pt-3 border-t border-paper-edge">
        <button id="archive-button" phx-click="archive" class="btn button text-sm">
          <.icon name="hero-archive-box" class="size-4" /> {gettext("Archivar grupo")}
        </button>
      </div>
    </section>
    """
  end

  defp member_actions_card(assigns) do
    ~H"""
    <section class="surface stack" id="member-actions">
      <h2 class="section-heading">{gettext("Tus opciones")}</h2>
      <p class="m-0 text-sm leading-relaxed text-ink-soft">
        {gettext(
          "Si te vas después del sorteo, solo se remienda tu eslabón de la cadena: quien te regalaba pasará a regalar a quien regalabas tú."
        )}
      </p>
      <div :if={@view.me.can_leave?}>
        <button
          id="leave-button"
          phx-click="leave"
          class="btn btn-ghost btn-sm btn-quiet-danger button button--ghost"
        >
          <.icon name="hero-arrow-right-start-on-rectangle" class="size-4" /> {gettext(
            "Abandonar grupo"
          )}
        </button>
      </div>
    </section>
    """
  end

  defp transfer_options(view) do
    view.roster
    |> Enum.filter(&(&1.status == "aceptada" and not &1.is_creator?))
    |> Enum.map(&{&1.name || gettext("Miembro"), &1.membership_id})
  end
end
