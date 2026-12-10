defmodule QuienEsMiAmigoInvisible.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    # Antes que nada: ninguna contraseña en los logs, ni en informes de caída.
    :ok = QuienEsMiAmigoInvisible.LogRedactor.install()

    children =
      [
        QuienEsMiAmigoInvisibleWeb.Telemetry,
        QuienEsMiAmigoInvisible.Repo,
        {DNSCluster,
         query: Application.get_env(:quien_es_mi_amigo_invisible, :dns_cluster_query) || :ignore},
        {Phoenix.PubSub, name: QuienEsMiAmigoInvisible.PubSub},
        # Web Push: quién tiene la app abierta (no se le envía push) y
        # envíos en segundo plano tras cada mensaje.
        # Particionado por clave (usuario): active?/2 busca en una sola
        # partición.
        {Registry,
         keys: {:duplicate, :key},
         name: QuienEsMiAmigoInvisible.Push.Online,
         partitions: System.schedulers_online()},
        {Task.Supervisor, name: QuienEsMiAmigoInvisible.TaskSupervisor},
        # Start a worker by calling: QuienEsMiAmigoInvisible.Worker.start_link(arg)
        # {QuienEsMiAmigoInvisible.Worker, arg},
        # Start to serve requests, typically the last entry
        QuienEsMiAmigoInvisibleWeb.Endpoint
      ] ++ notifications_worker() ++ quick_draw_janitor()

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: QuienEsMiAmigoInvisible.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    QuienEsMiAmigoInvisibleWeb.Endpoint.config_change(changed, removed)
    :ok
  end

  # Worker del outbox de emails (Notifications): arranca por defecto y
  # se desactiva con Application env `:notifications_worker: false`
  # (así está en config/test.exs, donde los tests lo arrancan con
  # start_supervised!/1). Sin leer Mix.env en runtime: seguro en releases.
  defp notifications_worker do
    if Application.get_env(:quien_es_mi_amigo_invisible, :notifications_worker, true) do
      [{QuienEsMiAmigoInvisible.Notifications.Worker, []}]
    else
      []
    end
  end

  # Limpieza de sorteos rápidos caducados; fuera en test (config/test.exs).
  defp quick_draw_janitor do
    if Application.get_env(:quien_es_mi_amigo_invisible, :quick_draw_janitor, true) do
      [{QuienEsMiAmigoInvisible.QuickDraws.Janitor, []}]
    else
      []
    end
  end
end
