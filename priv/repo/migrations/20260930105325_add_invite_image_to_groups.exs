defmodule QuienEsMiAmigoInvisible.Repo.Migrations.AddInviteImageToGroups do
  @moduledoc """
  Imagen de vista previa del enlace de invitación (PNG 1200×630 con el
  nombre del grupo, quién organiza, fecha y presupuesto) que se ve al
  compartirlo por WhatsApp o redes. La dibuja el navegador de quien crea
  el enlace; `invite_image_key` resume lo que muestra, para rehacerla si
  cambia.
  """

  use Ecto.Migration

  def change do
    alter table(:groups) do
      add :invite_image, :binary
      add :invite_image_key, :string
    end
  end
end
