defmodule QuienEsMiAmigoInvisibleWeb.GiftArt do
  @moduledoc """
  Ilustraciones planas (SVG en línea, colores de la web) para las ideas de
  regalo del sorteo rápido. Decorativas: `aria-hidden`.
  """

  use Phoenix.Component

  @ink "#131210"
  @paper "#f4efe6"
  @yellow "#ffd23f"
  @cyan "#18bcef"
  @red "#e10f4a"
  @pink "#ff6b86"

  attr :name, :atom, required: true
  attr :class, :any, default: nil

  def art(%{name: :originals} = assigns) do
    assigns = colors(assigns)

    ~H"""
    <svg viewBox="0 0 240 160" class={@class} aria-hidden="true" focusable="false">
      <.confetti c={@c} />
      <.sparkle x={58} y={42} size={11} fill={@c.ink} />
      <.sparkle x={188} y={72} size={8} fill={@c.paper} />
      <ellipse cx="120" cy="140" rx="64" ry="7" fill={@c.ink} opacity="0.16" />
      <rect
        x="72"
        y="80"
        width="96"
        height="58"
        rx="6"
        fill={@c.red}
        stroke={@c.ink}
        stroke-width="4"
      />
      <rect x="110" y="80" width="20" height="58" fill={@c.paper} stroke={@c.ink} stroke-width="4" />
      <rect
        x="64"
        y="62"
        width="112"
        height="24"
        rx="6"
        fill={@c.pink}
        stroke={@c.ink}
        stroke-width="4"
      />
      <rect x="110" y="62" width="20" height="24" fill={@c.paper} stroke={@c.ink} stroke-width="4" />
      <ellipse
        cx="103"
        cy="50"
        rx="18"
        ry="10"
        transform="rotate(-28 103 50)"
        fill={@c.paper}
        stroke={@c.ink}
        stroke-width="4"
      />
      <ellipse
        cx="137"
        cy="50"
        rx="18"
        ry="10"
        transform="rotate(28 137 50)"
        fill={@c.paper}
        stroke={@c.ink}
        stroke-width="4"
      />
      <circle cx="120" cy="58" r="7" fill={@c.yellow} stroke={@c.ink} stroke-width="4" />
      <.face x={120} y={106} spread={22} c={@c} eye_bg={@c.paper} />
    </svg>
    """
  end

  def art(%{name: :kitchen} = assigns) do
    assigns = colors(assigns)

    ~H"""
    <svg viewBox="0 0 240 160" class={@class} aria-hidden="true" focusable="false">
      <.confetti c={@c} />
      <.sparkle x={196} y={44} size={10} fill={@c.ink} />
      <path
        :for={x <- [106, 120, 134]}
        d={"M#{x} 54 q-7 -9 0 -18 q7 -9 0 -18"}
        fill="none"
        stroke={@c.paper}
        stroke-width="4"
        stroke-linecap="round"
      />
      <ellipse cx="124" cy="140" rx="60" ry="7" fill={@c.ink} opacity="0.16" />
      <path d="M156 80 c24 0 24 40 0 40" fill="none" stroke={@c.ink} stroke-width="10" />
      <rect
        x="84"
        y="62"
        width="72"
        height="76"
        rx="10"
        fill={@c.paper}
        stroke={@c.ink}
        stroke-width="4"
      />
      <rect x="86" y="74" width="68" height="7" fill={@c.yellow} />
      <ellipse cx="100" cy="112" rx="6" ry="3.5" fill={@c.pink} opacity="0.7" />
      <ellipse cx="140" cy="112" rx="6" ry="3.5" fill={@c.pink} opacity="0.7" />
      <.face x={120} y={102} spread={16} c={@c} />
      <circle cx="50" cy="124" r="19" fill={@c.yellow} stroke={@c.ink} stroke-width="4" />
      <circle
        :for={{x, y} <- [{43, 118}, {55, 116}, {50, 129}, {59, 127}]}
        cx={x}
        cy={y}
        r="2.6"
        fill={@c.ink}
      />
      <circle cx="196" cy="130" r="13" fill={@c.yellow} stroke={@c.ink} stroke-width="4" />
      <circle :for={{x, y} <- [{192, 127}, {200, 133}]} cx={x} cy={y} r="2.2" fill={@c.ink} />
    </svg>
    """
  end

  attr :c, :map, required: true

  defp confetti(assigns) do
    ~H"""
    <rect x="22" y="24" width="11" height="5" rx="1" fill={@c.red} transform="rotate(-20 27 26)" />
    <rect x="200" y="22" width="11" height="5" rx="1" fill={@c.paper} transform="rotate(30 205 24)" />
    <rect x="212" y="98" width="10" height="5" rx="1" fill={@c.ink} transform="rotate(-35 217 100)" />
    <rect x="30" y="74" width="9" height="5" rx="1" fill={@c.paper} transform="rotate(40 34 76)" />
    <circle cx="160" cy="22" r="3.5" fill={@c.ink} />
    <circle cx="84" cy="26" r="3" fill={@c.paper} />
    """
  end

  attr :x, :integer, required: true
  attr :y, :integer, required: true
  attr :size, :integer, required: true
  attr :fill, :string, required: true

  defp sparkle(assigns) do
    ~H"""
    <path
      d={"M#{@x} #{@y - @size} Q#{@x} #{@y} #{@x + @size} #{@y} Q#{@x} #{@y} #{@x} #{@y + @size} Q#{@x} #{@y} #{@x - @size} #{@y} Q#{@x} #{@y} #{@x} #{@y - @size} Z"}
      fill={@fill}
    />
    """
  end

  # Ojos con brillo y una sonrisa, como el logo.
  attr :x, :integer, required: true
  attr :y, :integer, required: true
  attr :spread, :integer, required: true
  attr :c, :map, required: true
  attr :eye_bg, :string, default: nil

  defp face(assigns) do
    ~H"""
    <%= for dx <- [-@spread, @spread] do %>
      <circle
        :if={@eye_bg}
        cx={@x + dx}
        cy={@y}
        r="8"
        fill={@eye_bg}
        stroke={@c.ink}
        stroke-width="3"
      />
      <circle cx={@x + dx} cy={@y} r="4.5" fill={@c.ink} />
      <circle cx={@x + dx + 1.6} cy={@y - 1.8} r="1.5" fill={@c.paper} />
    <% end %>
    <path
      d={"M#{@x - 9} #{@y + 13} Q#{@x} #{@y + 21} #{@x + 9} #{@y + 13}"}
      fill="none"
      stroke={@c.ink}
      stroke-width="4"
      stroke-linecap="round"
    />
    """
  end

  defp colors(assigns) do
    assign(assigns, :c, %{
      ink: @ink,
      paper: @paper,
      yellow: @yellow,
      cyan: @cyan,
      red: @red,
      pink: @pink
    })
  end
end
