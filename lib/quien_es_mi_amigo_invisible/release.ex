defmodule QuienEsMiAmigoInvisible.Release do
  @moduledoc """
  Tareas de release para producción (migraciones sin Mix disponible).

  El Dockerfile de producción las invoca al arrancar el contenedor:

      bin/quien_es_mi_amigo_invisible eval "QuienEsMiAmigoInvisible.Release.migrate()"
  """

  @app :quien_es_mi_amigo_invisible

  def migrate do
    load_app()

    for repo <- repos() do
      {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :up, all: true))
    end
  end

  def rollback(repo, version) do
    load_app()
    {:ok, _, _} = Ecto.Migrator.with_repo(repo, &Ecto.Migrator.run(&1, :down, to: version))
  end

  defp repos do
    Application.fetch_env!(@app, :ecto_repos)
  end

  defp load_app do
    Application.load(@app)
  end
end
