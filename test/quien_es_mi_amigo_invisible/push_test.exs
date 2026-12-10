defmodule QuienEsMiAmigoInvisible.PushTest do
  @moduledoc """
  Notificaciones del navegador: suscripciones, cuándo se envía un push
  (app sin mirar, con sonido como mucho una vez por minuto y chat) y
  limpieza de caducadas.
  El servicio de push es `PushTestAdapter`, que captura la petición tal
  cual saldría (Req.Test quita `content-encoding` antes del plug).
  """

  # Cambia la configuración global de :web_push: no puede ser async.
  use QuienEsMiAmigoInvisible.DataCase, async: false

  import Ecto.Query

  alias QuienEsMiAmigoInvisible.AccountsFixtures
  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisible.GroupsFixtures
  alias QuienEsMiAmigoInvisible.Push
  alias QuienEsMiAmigoInvisible.Push.Subscription
  alias QuienEsMiAmigoInvisible.Push.WebPush
  alias QuienEsMiAmigoInvisible.Repo

  setup do
    previous = Application.get_env(:quien_es_mi_amigo_invisible, :web_push)
    keys = WebPush.generate_vapid_keys()

    on_exit(fn -> Application.put_env(:quien_es_mi_amigo_invisible, :web_push, previous) end)
    push_service(keys, 201)

    creator = AccountsFixtures.user_fixture()
    setup = GroupsFixtures.drawn_group(creator, 3, %{name: "Push club"})
    giver = setup.creator
    conversation = GroupsFixtures.conversation_of!(giver.membership.id)

    receiver =
      Enum.find(setup.members, &(&1.membership.id == conversation.receiver_membership_id))

    %{giver: giver.user, receiver: receiver.user, conversation: conversation, vapid: keys}
  end

  # Configura Web Push con un "servicio de push" de pega que responde
  # `status` y deja cada petición en el buzón del test.
  defp push_service(keys, status) do
    Process.put(:push_test_status, status)

    Application.put_env(:quien_es_mi_amigo_invisible, :web_push,
      public_key: keys.public_key,
      private_key: keys.private_key,
      subject: "mailto:test@example.com",
      async: false,
      req_options: [adapter: QuienEsMiAmigoInvisible.PushTestAdapter]
    )
  end

  defp browser_params(endpoint \\ nil) do
    {ua_public, _private} = :crypto.generate_key(:ecdh, :prime256v1)

    %{
      "endpoint" =>
        endpoint || "https://push.example.test/send/#{System.unique_integer([:positive])}",
      "keys" => %{
        "p256dh" => WebPush.encode64(ua_public),
        "auth" => WebPush.encode64(:crypto.strong_rand_bytes(16))
      }
    }
  end

  defp scope(user), do: GroupsFixtures.scope(user)

  defp write(from, conversation, body) do
    {:ok, _} = Groups.send_message(scope(from), conversation.id, %{"body" => body})
  end

  describe "suscripciones" do
    test "guarda la suscripción con el idioma del dominio", %{giver: giver} do
      assert {:ok, %Subscription{locale: "en", user_id: user_id}} =
               Push.subscribe(scope(giver), browser_params(), "en")

      assert user_id == giver.id
    end

    test "el mismo navegador con otra cuenta se reasigna, no se duplica", ctx do
      params = browser_params()
      {:ok, _} = Push.subscribe(scope(ctx.giver), params, "es")
      {:ok, _} = Push.subscribe(scope(ctx.receiver), params, "es")

      assert [%Subscription{user_id: user_id}] = Repo.all(Subscription)
      assert user_id == ctx.receiver.id
    end

    test "rechaza endpoints no https y claves inválidas", %{giver: giver} do
      assert {:error, changeset} =
               Push.subscribe(scope(giver), browser_params("http://inseguro.test/x"), "es")

      assert "debe ser https" in errors_on(changeset).endpoint

      bad = put_in(browser_params(), ["keys", "auth"], "corta")
      assert {:error, changeset} = Push.subscribe(scope(giver), bad, "es")
      assert errors_on(changeset).auth != []
    end

    test "solo puedes borrar tus propias suscripciones", ctx do
      params = browser_params()
      {:ok, _} = Push.subscribe(scope(ctx.giver), params, "es")

      :ok = Push.unsubscribe(scope(ctx.receiver), params["endpoint"])
      assert Repo.aggregate(Subscription, :count) == 1

      :ok = Push.unsubscribe(scope(ctx.giver), params["endpoint"])
      assert Repo.aggregate(Subscription, :count) == 0
    end
  end

  describe "envío tras un mensaje" do
    setup ctx do
      {:ok, _} = Push.subscribe(scope(ctx.giver), browser_params(), "es")
      :ok
    end

    test "con la app cerrada envía un push cifrado y firmado con VAPID", ctx do
      write(ctx.receiver, ctx.conversation, "¿Qué talla?")

      assert_received {:push_request, request}
      assert request.method == :post
      assert request.url.host == "push.example.test"
      assert Req.Request.get_header(request, "content-encoding") == ["aes128gcm"]
      assert [ttl] = Req.Request.get_header(request, "ttl")
      assert String.to_integer(ttl) > 0

      assert ["vapid t=" <> rest] = Req.Request.get_header(request, "authorization")
      assert rest =~ ", k=#{ctx.vapid.public_key}"

      # Cabecera aes128gcm: sal (16) + tamaño de registro (4) + clave (1 + 65).
      assert <<_salt::binary-size(16), 4096::32, 65, _key::binary-size(65), _rest::binary>> =
               request.body
    end

    test "tus propios mensajes no te avisan", ctx do
      write(ctx.giver, ctx.conversation, "Hola")
      refute_received {:push_request, _}
    end

    test "con la app abierta y mirándola no se envía (ahí sale el toast)", ctx do
      :ok = Push.track_presence(ctx.giver.id, %{visible: true, focused: true})
      assert Push.active?(ctx.giver.id)

      write(ctx.receiver, ctx.conversation, "¿Estás?")
      refute_received {:push_request, _}

      # Al cerrar la app (fin del proceso / untrack) vuelve a avisar.
      Push.untrack_presence(ctx.giver.id)
      refute Push.active?(ctx.giver.id)

      write(ctx.receiver, ctx.conversation, "¿Y ahora?")
      assert_received {:push_request, _}
    end

    test "minimizada o sin foco sí avisa, salvo con ese mismo chat a la vista", ctx do
      :ok = Push.track_presence(ctx.giver.id, %{visible: false, focused: false})
      write(ctx.receiver, ctx.conversation, "uno")
      assert_received {:push_request, _}

      # Ventana visible pero sin foco (escritorio, detrás de otra) en otro sitio.
      :ok = Push.track_presence(ctx.giver.id, %{visible: true, focused: false})
      write(ctx.receiver, ctx.conversation, "dos")
      assert_received {:push_request, _}

      # Sin foco, pero con este chat abierto a la vista: lo está viendo.
      :ok =
        Push.track_presence(ctx.giver.id, %{
          visible: true,
          focused: false,
          conversation_id: ctx.conversation.id
        })

      write(ctx.receiver, ctx.conversation, "tres")
      refute_received {:push_request, _}
    end

    test "una presencia sin avisos recientes caduca (móvil congelado)" do
      now = System.monotonic_time(:second)

      assert Push.presence_fresh?(now - 30, now)
      refute Push.presence_fresh?(now - 41, now)
      refute Push.presence_fresh?(nil, now)
    end

    test "cada mensaje actualiza el aviso; suena el primero hasta que lo lees", ctx do
      write(ctx.receiver, ctx.conversation, "uno")
      assert_received {:push_request, _}

      write(ctx.receiver, ctx.conversation, "dos")
      assert_received {:push_request, _}

      assert {:ok, _entry, false} =
               Groups.claim_push_notification(scope(ctx.giver), ctx.conversation.id)

      # Pasado un minuto desde el último que sonó, vuelve a sonar.
      Repo.update_all(
        from(c in QuienEsMiAmigoInvisible.Groups.Conversation,
          where: c.id == ^ctx.conversation.id
        ),
        set: [giver_pushed_at: DateTime.add(DateTime.utc_now(), -61, :second)]
      )

      assert {:ok, _entry, true} =
               Groups.claim_push_notification(scope(ctx.giver), ctx.conversation.id)

      :ok = Groups.mark_conversation_read(scope(ctx.giver), ctx.conversation.id)
      write(ctx.receiver, ctx.conversation, "tres")
      assert_received {:push_request, _}
    end

    test "ya leído en otro dispositivo, o si el último mensaje es tuyo, no se avisa", ctx do
      write(ctx.receiver, ctx.conversation, "x")
      assert_received {:push_request, _}

      :ok = Groups.mark_conversation_read(scope(ctx.giver), ctx.conversation.id)
      assert :skip = Groups.claim_push_notification(scope(ctx.giver), ctx.conversation.id)

      write(ctx.giver, ctx.conversation, "yo")
      assert :skip = Groups.claim_push_notification(scope(ctx.giver), ctx.conversation.id)
    end

    test "una suscripción caducada (410) se borra", ctx do
      push_service(ctx.vapid, 410)

      write(ctx.receiver, ctx.conversation, "¿Sigues ahí?")

      assert Repo.aggregate(Subscription, :count) == 0
    end

    test "sin claves VAPID no se envía nada", ctx do
      Application.put_env(:quien_es_mi_amigo_invisible, :web_push, async: false)
      refute Push.enabled?()

      write(ctx.receiver, ctx.conversation, "Hola")
      refute_received {:push_request, _}
    end
  end

  describe "aviso de prueba" do
    test "llega a la suscripción de este navegador aunque tengas la app abierta", ctx do
      params = browser_params()
      {:ok, _} = Push.subscribe(scope(ctx.giver), params, "es")
      :ok = Push.track_presence(ctx.giver.id, %{visible: true, focused: true})

      assert :ok = Push.send_test(scope(ctx.giver), params["endpoint"])
      assert_received {:push_request, request}
      assert URI.to_string(request.url) == params["endpoint"]
    end

    test "no sirve con la suscripción de otra persona", ctx do
      params = browser_params()
      {:ok, _} = Push.subscribe(scope(ctx.giver), params, "es")

      assert {:error, :not_found} = Push.send_test(scope(ctx.receiver), params["endpoint"])
      refute_received {:push_request, _}
    end
  end

  describe "payload/2" do
    test "respeta el anonimato, va en el idioma de la suscripción y enlaza a su dominio", ctx do
      write(ctx.giver, ctx.conversation, "Pista")

      [entry] = Groups.list_inbox(scope(ctx.receiver), only: ctx.conversation.id)
      entry = put_in(entry.last_message.mine?, false)

      en = Push.payload("en", entry)
      es = Push.payload("es", entry)

      assert en.title == "New message · Your Secret Santa"
      assert es.title == "Nuevo mensaje · Tu amigo invisible"
      assert en.body == "Push club: Pista"
      assert en.url =~ "en.localhost"
      assert en.url =~ "/conversations/#{ctx.conversation.id}"
      assert en.tag == "chat-#{ctx.conversation.id}"
      assert en.silent == false
      assert Push.payload("es", entry, false).silent == true
    end
  end
end
