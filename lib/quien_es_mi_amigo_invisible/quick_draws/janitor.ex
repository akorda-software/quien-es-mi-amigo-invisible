defmodule QuienEsMiAmigoInvisible.QuickDraws.Janitor do
  @moduledoc """
  Borra cada hora los sorteos rápidos caducados
  (`QuickDraws.purge_expired/1`). Como el worker de notificaciones: el
  primer barrido va con retraso (la DB puede no estar migrada aún), los
  errores solo se loguean y en `:test` no arranca
  (`config :quien_es_mi_amigo_invisible, quick_draw_janitor: false`).
  """

  use GenServer

  require Logger

  alias QuienEsMiAmigoInvisible.QuickDraws

  @tick_ms :timer.hours(1)
  @initial_delay_ms :timer.seconds(30)

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  @impl true
  def init(opts) do
    Process.send_after(self(), :tick, Keyword.get(opts, :initial_delay, @initial_delay_ms))
    {:ok, %{tick: Keyword.get(opts, :tick, @tick_ms)}}
  end

  @impl true
  def handle_info(:tick, state) do
    purge()
    Process.send_after(self(), :tick, state.tick)
    {:noreply, state}
  end

  def handle_info(_other, state), do: {:noreply, state}

  defp purge do
    case QuickDraws.purge_expired() do
      0 -> :ok
      count -> Logger.info("sorteos rápidos caducados borrados: #{count}")
    end
  rescue
    exception ->
      Logger.warning("limpieza de sorteos rápidos falló: #{inspect(exception.__struct__)}")
  end
end
