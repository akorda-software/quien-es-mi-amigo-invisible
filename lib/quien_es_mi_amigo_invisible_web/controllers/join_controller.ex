defmodule QuienEsMiAmigoInvisibleWeb.JoinController do
  @moduledoc """
  Entrar en un grupo con su enlace de invitación (`/join/<token>`).

    * Sin sesión: se ve el billete del grupo y se ofrece crear cuenta o
      entrar; la vuelta tras el login (también con Google) es a este
      enlace (`:user_return_to`).
    * Con sesión: botón "Unirme" (POST). Si ya estás dentro, directo al
      grupo.
    * Enlace inexistente, cambiado o grupo ya sorteado/cancelado: aviso
      amable.

  Página privada (`noindex`), pero con vista previa propia al compartirla
  por WhatsApp o redes: "Te invitan al amigo invisible «…»".
  """

  use QuienEsMiAmigoInvisibleWeb, :controller

  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisibleWeb.GroupComponents, as: GC
  alias QuienEsMiAmigoInvisibleWeb.Locale

  def show(conn, %{"token" => token}) do
    case Groups.get_invite_preview(token) do
      {:ok, preview} ->
        scope = conn.assigns[:current_scope]

        if scope && already_in?(scope, preview.group_id) do
          redirect(conn, to: ~p"/groups/#{preview.group_id}")
        else
          locale = conn.assigns.locale

          conn
          |> maybe_remember_return(scope, token)
          |> render(:show,
            token: token,
            invitation: preview,
            page_title: gettext("Únete a «%{group}»", group: preview.group_name),
            share_title:
              gettext("Te invitan al amigo invisible «%{group}»", group: preview.group_name),
            share_description: share_description(preview),
            share_url: Locale.url_for(locale, ~p"/join/#{token}"),
            share_image: share_image(preview, token, locale),
            share_image_alt:
              gettext("Invitación al amigo invisible «%{group}»", group: preview.group_name)
          )
        end

      {:error, :not_found} ->
        conn
        |> put_status(:not_found)
        |> render(:show, token: token, invitation: nil, page_title: gettext("Enlace no válido"))
    end
  end

  def create(conn, %{"token" => token}) do
    case conn.assigns[:current_scope] do
      nil ->
        conn
        |> put_session(:user_return_to, ~p"/join/#{token}")
        |> redirect(to: ~p"/users/log-in")

      scope ->
        case Groups.join_by_link(scope, token) do
          {:ok, %{group_id: group_id, joined?: joined?}} ->
            message =
              if joined?,
                do: gettext("¡Ya estás dentro! Ahora, a esperar el sorteo."),
                else: gettext("Ya estabas en este grupo.")

            conn
            |> put_flash(:info, message)
            |> redirect(to: ~p"/groups/#{group_id}")

          {:error, :not_found} ->
            conn
            |> put_flash(:error, gettext("Este enlace ya no es válido. Pide uno nuevo."))
            |> redirect(to: ~p"/dashboard")

          {:error, reason} ->
            conn
            |> put_flash(:error, GC.error_label(reason))
            |> redirect(to: ~p"/join/#{token}")
        end
    end
  end

  @doc """
  Imagen de vista previa del enlace (PNG que dibujó quien invita). Sin
  sesión ni pipeline: la piden los bots de WhatsApp, X o Facebook.
  """
  def image(conn, %{"token" => token}) do
    case Groups.invite_image(token) do
      {:ok, png, _key} ->
        conn
        |> put_resp_content_type("image/png", nil)
        |> put_resp_header("cache-control", "public, max-age=86400")
        |> send_resp(200, png)

      :error ->
        send_resp(conn, 404, "")
    end
  end

  # "Organiza Ana · 24 dic 2026 · 20 EUR. Apúntate y espera al sorteo."
  defp share_description(preview) do
    details =
      [
        gettext("Organiza %{name}", name: preview.creator_name),
        preview.date_enabled && preview.exchange_date && GC.format_date(preview.exchange_date),
        preview.budget_enabled && preview.budget_amount &&
          "#{Decimal.normalize(preview.budget_amount) |> Decimal.to_string(:normal)} #{preview.budget_currency}"
      ]
      |> Enum.filter(&is_binary/1)
      |> Enum.join(" · ")

    details <> ". " <> gettext("Apúntate con tu cuenta y espera al sorteo.")
  end

  # La imagen propia del grupo si ya existe (con la clave para que las
  # redes no enseñen una versión vieja); si no, la genérica de invitación.
  defp share_image(%{invite_image_key: key}, token, locale) when is_binary(key),
    do: Locale.url_for(locale, ~p"/join/#{token}/image.png?v=#{key}")

  defp share_image(_preview, _token, locale),
    do: Locale.url_for(locale, "/images/og-invite-#{locale}.png")

  defp already_in?(scope, group_id) do
    match?({:ok, %{me: %{status: "aceptada"}}}, Groups.get_group_view(scope, group_id))
  end

  # Tras crear la cuenta o entrar (también con Google) se vuelve aquí.
  defp maybe_remember_return(conn, nil, token),
    do: put_session(conn, :user_return_to, ~p"/join/#{token}")

  defp maybe_remember_return(conn, _scope, _token), do: conn
end
