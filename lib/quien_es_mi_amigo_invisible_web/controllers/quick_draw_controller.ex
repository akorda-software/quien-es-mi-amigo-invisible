defmodule QuienEsMiAmigoInvisibleWeb.QuickDrawController do
  @moduledoc """
  Imagen de vista previa de un sorteo rápido (`/s/:slug/image.png`), la
  PNG que dibujó el navegador de quien organiza. Sin sesión ni pipeline:
  la piden los bots de WhatsApp, X o Facebook.
  """

  use QuienEsMiAmigoInvisibleWeb, :controller

  alias QuienEsMiAmigoInvisible.QuickDraws

  def image(conn, %{"slug" => slug}) do
    case QuickDraws.share_image(slug) do
      {:ok, png} ->
        conn
        |> put_resp_content_type("image/png", nil)
        |> put_resp_header("cache-control", "public, max-age=86400")
        |> put_resp_header("x-content-type-options", "nosniff")
        |> send_resp(200, png)

      :error ->
        send_resp(conn, 404, "")
    end
  end
end
