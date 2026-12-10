defmodule QuienEsMiAmigoInvisibleWeb.UserLive.EmailFailureTest do
  @moduledoc """
  Si el proveedor de correo falla, las pantallas de cuenta no se caen: el
  registro deja la cuenta creada y explica cómo pedir el email otra vez.
  """

  # Cambia la config global del Mailer: no puede correr en paralelo.
  use QuienEsMiAmigoInvisibleWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest
  import QuienEsMiAmigoInvisible.AccountsFixtures

  alias QuienEsMiAmigoInvisible.Accounts
  alias QuienEsMiAmigoInvisible.FailingMailerAdapter

  @mailer QuienEsMiAmigoInvisible.Mailer

  defp break_mailer(mode) do
    original = Application.get_env(:quien_es_mi_amigo_invisible, @mailer)

    Application.put_env(:quien_es_mi_amigo_invisible, @mailer,
      adapter: FailingMailerAdapter,
      mode: mode
    )

    on_exit(fn -> Application.put_env(:quien_es_mi_amigo_invisible, @mailer, original) end)
  end

  defp register(conn, email) do
    {:ok, lv, _html} = live(conn, ~p"/users/register")

    lv
    |> form("#registration-form",
      user:
        valid_user_attributes(
          email: email,
          password: valid_user_password(),
          password_confirmation: valid_user_password()
        )
    )
    |> render_submit()
    |> follow_redirect(conn, ~p"/users/log-in")
  end

  for mode <- [:error, :raise] do
    test "registro con el correo caído (#{mode}): cuenta creada y aviso, sin caerse", %{
      conn: conn
    } do
      break_mailer(unquote(mode))
      email = unique_user_email()

      log =
        capture_log(fn ->
          assert {:ok, lv, html} = register(conn, email)
          assert html =~ "no hemos podido enviarte el email de confirmación"
          assert has_element?(lv, "#resend-confirmation-link")
        end)

      assert log =~ "email de cuenta no enviado"

      user = Accounts.get_user_by_email(email)
      assert user
      refute user.confirmed_at
    end
  end

  test "deliver_user_confirmation_instructions devuelve error en vez de lanzar" do
    user = unconfirmed_user_fixture()
    break_mailer(:raise)

    capture_log(fn ->
      assert {:error, {:exception, "smtp explotó"}} =
               Accounts.deliver_user_confirmation_instructions(user, &"/users/confirm/#{&1}")
    end)
  end

  test "la pantalla de login enlaza al reenvío de la confirmación", %{conn: conn} do
    {:ok, lv, _html} = live(conn, ~p"/users/log-in")

    {:ok, _lv, html} =
      lv
      |> element("#resend-confirmation-link")
      |> render_click()
      |> follow_redirect(conn, ~p"/users/confirm")

    assert html =~ "user[email]"
  end
end
