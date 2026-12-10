defmodule QuienEsMiAmigoInvisible.Notifications.Worker do
  @moduledoc """
  Worker del outbox de notificaciones (SPEC sección 11).

  Cada tick (30s por defecto): produce recordatorios con
  `Notifications.enqueue_reminders/1` y drena el outbox con
  `Notifications.drain/0`.

  Arranque diferido: el primer tick se programa con `initial_delay`
  (por defecto 5s) y **nunca** se consulta la DB en `init/1`, para que
  la app levante aunque la migración de `notifications` aún no se haya
  ejecutado; los errores de cada tick se capturan y solo se loguean
  (id, kind y razón; jamás cuerpo de email ni secretos).

  En `:test` no se supervisa desde el árbol de la aplicación
  (`config/test.exs` fija `notifications_worker: false`; ver
  `QuienEsMiAmigoInvisible.Application`): los tests lo arrancan con
  `start_supervised!/1` y disparan ticks manualmente con `send(pid, :tick)`,
  sin sleeps.
  """

  use GenServer

  require Logger

  alias QuienEsMiAmigoInvisible.Notifications

  @default_tick_ms :timer.seconds(30)
  @default_initial_delay_ms :timer.seconds(5)

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  @impl true
  def init(opts) do
    tick =
      Keyword.get_lazy(opts, :tick, fn ->
        Application.get_env(
          :quien_es_mi_amigo_invisible,
          :notifications_tick_ms,
          @default_tick_ms
        )
      end)

    initial_delay = Keyword.get(opts, :initial_delay, @default_initial_delay_ms)

    # Sin polling inmediato: la DB puede no estar migrada todavía.
    Process.send_after(self(), :tick, initial_delay)

    {:ok, %{tick: tick}}
  end

  @impl true
  def handle_info(:tick, state) do
    run_tick_safely()
    Process.send_after(self(), :tick, state.tick)
    {:noreply, state}
  end

  # Mensajes ajenos (p. ej. el adaptador de email de test avisa al proceso
  # que envía): se ignoran en vez de tumbar el worker.
  def handle_info(_other, state), do: {:noreply, state}

  defp run_tick_safely do
    today = Date.utc_today()

    {:ok, _reminders} = Notifications.enqueue_reminders(today)
    {:ok, _summary} = Notifications.drain()
  rescue
    exception ->
      # El mensaje de la excepción puede filtrar correos o credenciales:
      # solo se loguea la clase (módulo) de la excepción.
      Logger.warning("notifications worker tick falló: #{inspect(exception.__struct__)}")

      :error
  catch
    kind, reason ->
      Logger.warning("notifications worker tick falló: #{inspect(kind)} #{safe_reason(reason)}")

      :error
  end

  # Clase de razón segura para logs: los términos crudos (binarios,
  # mapas del adapter, etc.) pueden contener correos o credenciales.
  defp safe_reason(reason) when is_atom(reason), do: inspect(reason)
  defp safe_reason(%{__struct__: module}) when is_atom(module), do: inspect(module)
  defp safe_reason(_other), do: ":unclassified"
end
