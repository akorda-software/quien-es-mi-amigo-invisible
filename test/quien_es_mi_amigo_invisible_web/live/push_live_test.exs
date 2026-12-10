defmodule QuienEsMiAmigoInvisibleWeb.PushLiveTest do
  @moduledoc """
  Web: tarjeta de avisos del navegador en la bandeja, manifest de la web
  instalable y el LiveView invisible de la landing.
  """

  # Cambia la configuración global de :web_push: no puede ser async.
  use QuienEsMiAmigoInvisibleWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import QuienEsMiAmigoInvisible.GroupsFixtures

  alias QuienEsMiAmigoInvisible.Accounts.User
  alias QuienEsMiAmigoInvisible.AccountsFixtures
  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisible.Push.Subscription
  alias QuienEsMiAmigoInvisible.Push.WebPush
  alias QuienEsMiAmigoInvisible.Repo
  alias QuienEsMiAmigoInvisibleWeb.InboxBeaconLive

  setup do
    previous = Application.get_env(:quien_es_mi_amigo_invisible, :web_push)
    on_exit(fn -> Application.put_env(:quien_es_mi_amigo_invisible, :web_push, previous) end)
    :ok
  end

  defp enable_push do
    keys = WebPush.generate_vapid_keys()

    Application.put_env(:quien_es_mi_amigo_invisible, :web_push,
      public_key: keys.public_key,
      private_key: keys.private_key,
      async: false,
      req_options: [adapter: QuienEsMiAmigoInvisible.PushTestAdapter]
    )

    keys
  end

  defp browser_subscription do
    {ua_public, _private} = :crypto.generate_key(:ecdh, :prime256v1)

    %{
      "endpoint" => "https://push.example.test/send/#{System.unique_integer([:positive])}",
      "keys" => %{
        "p256dh" => WebPush.encode64(ua_public),
        "auth" => WebPush.encode64(:crypto.strong_rand_bytes(16))
      }
    }
  end

  describe "tarjeta de avisos en la bandeja" do
    test "sin Web Push configurado no se ofrece", %{conn: conn} do
      conn = log_in_user(conn, AccountsFixtures.user_fixture())
      {:ok, view, _html} = live(conn, ~p"/chats")

      refute has_element?(view, "#push-toggle")
    end

    test "con Web Push lleva la clave pública para el navegador", %{conn: conn} do
      keys = enable_push()
      conn = log_in_user(conn, AccountsFixtures.user_fixture())
      {:ok, view, _html} = live(conn, ~p"/chats")

      assert has_element?(view, ~s(#push-toggle[data-vapid-key="#{keys.public_key}"]))
      assert has_element?(view, "#push-toggle-button")
    end

    test "suscribir y desuscribir este navegador", %{conn: conn} do
      enable_push()
      user = AccountsFixtures.user_fixture()
      {:ok, view, _html} = live(log_in_user(conn, user), ~p"/chats")
      params = browser_subscription()

      assert render_hook(view, "push:subscribe", params)
      assert [%Subscription{user_id: user_id, locale: "es"}] = Repo.all(Subscription)
      assert user_id == user.id

      render_hook(view, "push:unsubscribe", %{"endpoint" => params["endpoint"]})
      assert Repo.all(Subscription) == []
    end

    test "el botón Probar envía un aviso a este navegador", %{conn: conn} do
      enable_push()
      user = AccountsFixtures.user_fixture()
      {:ok, view, _html} = live(log_in_user(conn, user), ~p"/chats")
      params = browser_subscription()
      render_hook(view, "push:subscribe", params)

      assert has_element?(view, "#push-test-button")
      # El adaptador de push responde 201 (enviado) en el proceso del LiveView.
      render_hook(view, "push:test", %{"endpoint" => params["endpoint"]})
      assert_reply(view, %{ok: true})

      render_hook(view, "push:test", %{"endpoint" => "https://push.example.test/otro"})
      assert_reply(view, %{ok: false})
    end

    test "una suscripción inválida no se guarda", %{conn: conn} do
      enable_push()
      {:ok, view, _html} = live(log_in_user(conn, AccountsFixtures.user_fixture()), ~p"/chats")

      render_hook(view, "push:subscribe", %{"endpoint" => "http://x.test", "keys" => %{}})
      assert Repo.all(Subscription) == []
    end
  end

  describe "visibilidad de la pestaña" do
    test "minimizada o sin foco deja de contar como mirando (sí hay push) y al volver cuenta",
         %{conn: conn} do
      user = AccountsFixtures.user_fixture()
      {:ok, view, _html} = live(log_in_user(conn, user), ~p"/dashboard")

      assert QuienEsMiAmigoInvisible.Push.active?(user.id)

      view
      |> element("#inbox-visibility")
      |> render_hook("inbox:visibility", %{"visible" => false, "focused" => false})

      refute QuienEsMiAmigoInvisible.Push.active?(user.id)

      view
      |> element("#inbox-visibility")
      |> render_hook("inbox:visibility", %{"visible" => true, "focused" => false})

      refute QuienEsMiAmigoInvisible.Push.active?(user.id)

      view
      |> element("#inbox-visibility")
      |> render_hook("inbox:visibility", %{"visible" => true, "focused" => true})

      assert QuienEsMiAmigoInvisible.Push.active?(user.id)
    end

    test "el estado de la tarjeta vive en un hijo (LiveView no lo pisa al reconectar)", %{
      conn: conn
    } do
      enable_push()
      {:ok, view, _html} = live(log_in_user(conn, AccountsFixtures.user_fixture()), ~p"/chats")

      assert has_element?(view, "#push-toggle[phx-update=ignore] > [data-push-card][data-state]")
      refute has_element?(view, "#push-toggle[data-state]")
    end
  end

  describe "manifest" do
    test "en el idioma del dominio", %{conn: conn} do
      es = conn |> get("/manifest.webmanifest") |> json_manifest()

      en =
        %{build_conn() | host: "en.localhost"} |> get("/manifest.webmanifest") |> json_manifest()

      assert es["name"] == "Quién es mi amigo invisible"
      assert en["name"] == "Who's my Secret Santa"
      assert en["lang"] == "en"
      assert en["display"] == "standalone"
      assert [%{"sizes" => "192x192"}, %{"sizes" => "512x512"}] = en["icons"]
    end
  end

  describe "landing con sesión" do
    test "incrusta el LiveView de avisos solo con sesión", %{conn: conn} do
      refute conn |> get(~p"/") |> html_response(200) =~ "inbox-beacon-root"

      user = AccountsFixtures.user_fixture()
      assert conn |> log_in_user(user) |> get(~p"/") |> html_response(200) =~ "inbox-beacon-root"
    end

    test "muestra el toast cuando te escriben", %{conn: conn} do
      creator = AccountsFixtures.user_fixture()
      setup = drawn_group(creator, 3)
      conversation = conversation_of!(setup.creator.membership.id)

      sender =
        conversation.receiver_membership_id
        |> reload_membership()
        |> Map.fetch!(:user_id)
        |> then(&Repo.get!(User, &1))

      {:ok, view, _html} = live_isolated(log_in_user(conn, creator), InboxBeaconLive)

      {:ok, _} = Groups.send_message(scope(sender), conversation.id, %{"body" => "¡Hola!"})

      assert has_element?(view, "#flash-chat", "¡Hola!")
    end
  end

  defp json_manifest(conn) do
    assert ["application/manifest+json" <> _] = get_resp_header(conn, "content-type")
    JSON.decode!(conn.resp_body)
  end
end
