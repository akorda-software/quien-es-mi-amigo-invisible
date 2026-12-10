defmodule QuienEsMiAmigoInvisible.Push do
  @moduledoc """
  Notificaciones del navegador (Web Push) para mensajes de chat nuevos
  con la app cerrada.

    * El usuario activa los avisos en cada navegador (`subscribe/3`); la
      suscripción se guarda con el idioma del dominio donde se activó.
    * Tras cada mensaje, `Groups` llama a `dispatch_new_message/2` para
      la otra persona. Solo se avisa si:
      - Web Push está configurado (claves VAPID, ver `enabled?/0`);
      - no está mirando la app (`active?/2`): cada pantalla con sesión
        informa cada pocos segundos de si está visible y con el foco
        (`track_presence/2`); si deja de informar, caduca. Una ventana
        sin foco en el escritorio o el móvil en segundo plano no cuentan;
      - tiene algún navegador suscrito;
      - tiene algo sin leer en ese chat. Suena el primer aviso desde que
        lo leíste y, después, como mucho uno por minuto; entre medias el
        aviso se actualiza en silencio (`Groups.claim_push_notification/2`).
    * El aviso respeta el anonimato de la bandeja ("Tu amigo invisible",
      nombre solo en clásica, color en ciega) y al pulsarlo abre el chat
      en el dominio de su idioma. `tag` por chat: se sustituye, no apila.
    * Suscripciones caducadas (404/410) se borran al intentar enviar.

  Configuración (`config :quien_es_mi_amigo_invisible, :web_push`):
  `public_key`, `private_key`, `subject`, `async` (envío en un Task, por
  defecto `true`) y `req_options` (tests).
  """

  use Gettext, backend: QuienEsMiAmigoInvisibleWeb.Gettext

  import Ecto.Query

  require Logger

  alias QuienEsMiAmigoInvisible.Accounts.Scope
  alias QuienEsMiAmigoInvisible.Accounts.User
  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisible.Push.Subscription
  alias QuienEsMiAmigoInvisible.Push.WebPush
  alias QuienEsMiAmigoInvisible.Repo
  alias QuienEsMiAmigoInvisibleWeb.GroupComponents

  @online __MODULE__.Online
  @tasks QuienEsMiAmigoInvisible.TaskSupervisor
  @preview_length 120

  ## Configuración

  defp config, do: Application.get_env(:quien_es_mi_amigo_invisible, :web_push, [])

  @doc "¿Hay claves VAPID configuradas? Sin ellas no se ofrece ni se envía nada."
  def enabled? do
    is_binary(config()[:public_key]) and is_binary(config()[:private_key])
  end

  @doc "Clave pública VAPID (base64url) para `pushManager.subscribe` en el navegador."
  def public_key, do: config()[:public_key]

  defp vapid do
    %{
      public_key: config()[:public_key],
      private_key: config()[:private_key],
      subject: config()[:subject] || "mailto:support@akorda.es"
    }
  end

  ## Suscripciones

  @doc """
  Guarda (o reasigna) la suscripción de este navegador al usuario.
  `params` es `PushSubscription.toJSON()`:
  `%{"endpoint" => url, "keys" => %{"p256dh" => .., "auth" => ..}}`.
  """
  def subscribe(%Scope{user: %User{} = user}, params, locale) when is_map(params) do
    keys = if is_map(params["keys"]), do: params["keys"], else: %{}

    %Subscription{user_id: user.id, locale: locale_or_default(locale)}
    |> Subscription.changeset(%{
      endpoint: params["endpoint"],
      p256dh: keys["p256dh"],
      auth: keys["auth"]
    })
    |> Repo.insert(
      on_conflict: {:replace, [:user_id, :p256dh, :auth, :locale, :updated_at]},
      conflict_target: :endpoint,
      returning: true
    )
  end

  @doc "Borra la suscripción de este navegador (solo si es del usuario)."
  def unsubscribe(%Scope{user: %User{} = user}, endpoint) when is_binary(endpoint) do
    Repo.delete_all(
      from s in Subscription, where: s.user_id == ^user.id and s.endpoint == ^endpoint
    )

    :ok
  end

  def unsubscribe(_scope, _endpoint), do: :ok

  defp locale_or_default(locale) when locale in ~w(es en), do: locale
  defp locale_or_default(_locale), do: "es"

  ## Presencia

  # Cada pantalla con sesión informa de si se está mirando (visible y con
  # el foco) cada pocos segundos. Si deja de informar (móvil congelado,
  # aviso de "segundo plano" perdido por el camino) caduca sola.
  @presence_ttl_seconds 40

  @doc """
  Registra o actualiza el estado de la pantalla del proceso actual.

  `state`: `visible` (la pestaña se ve), `focused` (la ventana tiene el
  foco: en el escritorio, una ventana tapada o sin foco sigue "visible")
  y `conversation_id` (el chat abierto, o `nil`). Se borra solo cuando el
  proceso termina, o antes con `untrack_presence/1`.
  """
  def track_presence(user_id, state) when is_map(state) do
    value = %{
      visible: Map.get(state, :visible, true),
      focused: Map.get(state, :focused, true),
      conversation_id: Map.get(state, :conversation_id),
      at: System.monotonic_time(:second)
    }

    # Registry con claves duplicadas por usuario (búsqueda directa por
    # clave en active?/2); sin update_value en ese modo: se sustituye.
    :ok = Registry.unregister(@online, user_id)
    {:ok, _owner} = Registry.register(@online, user_id, value)
    :ok
  end

  @doc "Deja de contar la pantalla del proceso actual."
  def untrack_presence(user_id) do
    Registry.unregister(@online, user_id)
  end

  @doc """
  ¿Está el usuario mirando la app ahora mismo? Sí si alguna pantalla con
  aviso reciente está visible y con el foco, o visible con ese mismo chat
  abierto (`conversation_id`). Entonces no se envía push: ya ve el toast
  o el mensaje.
  """
  def active?(user_id, conversation_id \\ nil) do
    now = System.monotonic_time(:second)

    @online
    |> Registry.lookup(user_id)
    |> Enum.any?(fn {_pid, presence} ->
      presence_fresh?(presence.at, now) and presence.visible and
        (presence.focused or
           (conversation_id != nil and presence.conversation_id == conversation_id))
    end)
  end

  @doc """
  ¿Es reciente un aviso de presencia (`System.monotonic_time(:second)`)?
  """
  def presence_fresh?(at, now \\ System.monotonic_time(:second))
  def presence_fresh?(at, now) when is_integer(at), do: now - at <= @presence_ttl_seconds
  def presence_fresh?(_at, _now), do: false

  ## Envío

  @doc """
  Punto de entrada tras el commit de un mensaje: avisa a `user_id` del
  chat `conversation_id` si procede (ver moduledoc). Nunca falla: los
  errores de envío solo se registran.
  """
  def dispatch_new_message(user_id, conversation_id) do
    cond do
      not enabled?() ->
        :ok

      Keyword.get(config(), :async, true) ->
        {:ok, _pid} =
          Task.Supervisor.start_child(@tasks, fn ->
            notify_new_message(user_id, conversation_id)
          end)

        :ok

      true ->
        notify_new_message(user_id, conversation_id)
    end
  end

  @doc false
  def notify_new_message(user_id, conversation_id) do
    outcome =
      with {:active, false} <- {:active, active?(user_id, conversation_id)},
           {:subscriptions, [_ | _] = subscriptions} <-
             {:subscriptions, Repo.all(from s in Subscription, where: s.user_id == ^user_id)},
           %User{} = user <- Repo.get(User, user_id),
           {:ok, entry, alert?} <-
             Groups.claim_push_notification(Scope.for_user(user), conversation_id) do
        results = Enum.map(subscriptions, &deliver(&1, payload_fun(entry, alert?)))
        "#{if alert?, do: "sent", else: "sent silently"} #{inspect(results)}"
      else
        {:active, true} -> "skipped: app open"
        {:subscriptions, []} -> "skipped: no subscriptions"
        _ -> "skipped: nothing unread"
      end

    # Sin contenido ni endpoints: solo ids, para poder seguir los avisos.
    Logger.info("push user=#{user_id} chat=#{conversation_id} #{outcome}")
    :ok
  end

  defp payload_fun(entry, alert?), do: &payload(&1, entry, alert?)

  @doc """
  Aviso de prueba a la suscripción de este navegador (`endpoint`) del
  usuario, sin mirar si tiene la app abierta: sirve para comprobar que el
  dispositivo los recibe. Devuelve `:ok` o `{:error, reason}`.
  """
  def send_test(%Scope{user: %User{} = user}, endpoint) when is_binary(endpoint) do
    with {:enabled, true} <- {:enabled, enabled?()},
         %Subscription{} = subscription <-
           Repo.get_by(Subscription, user_id: user.id, endpoint: endpoint) do
      result = deliver(subscription, &test_payload/1)
      Logger.info("push test user=#{user.id} #{inspect(result)}")
      if result == :ok, do: :ok, else: {:error, result}
    else
      {:enabled, false} -> {:error, :disabled}
      nil -> {:error, :not_found}
    end
  end

  def send_test(_scope, _endpoint), do: {:error, :not_found}

  defp deliver(%Subscription{} = subscription, payload_fun) do
    payload = subscription.locale |> payload_fun.() |> JSON.encode!()

    case WebPush.send(subscription, payload, vapid(),
           req_options: Keyword.get(config(), :req_options, [])
         ) do
      {:ok, _status} ->
        :ok

      {:error, :gone} ->
        Repo.delete(subscription)
        :gone

      {:error, reason} ->
        # Sin endpoint ni claves en el log: solo el id y la clase de error.
        Logger.warning("push #{subscription.id} falló: #{reason_class(reason)}")
        :failed
    end
  end

  @doc """
  Contenido del aviso. `alert?` falso: actualiza el aviso del chat con el
  último mensaje sin volver a sonar (ver `Groups.claim_push_notification/2`).
  """
  def payload(locale, entry, alert? \\ true) do
    Gettext.with_locale(QuienEsMiAmigoInvisibleWeb.Gettext, locale, fn ->
      who = GroupComponents.chat_peer_text(entry)

      %{
        title: gettext("Nuevo mensaje · %{who}", who: who),
        body:
          "#{entry.group_name}: #{GroupComponents.chat_preview(entry.last_message.body, @preview_length)}",
        url: QuienEsMiAmigoInvisibleWeb.Locale.url_for(locale, "/conversations/#{entry.id}"),
        tag: "chat-#{entry.id}",
        silent: not alert?
      }
    end)
  end

  defp test_payload(locale) do
    Gettext.with_locale(QuienEsMiAmigoInvisibleWeb.Gettext, locale, fn ->
      %{
        title: gettext("Avisos activados"),
        body: gettext("Así te avisaremos cuando te escriban y no tengas la app abierta."),
        url: QuienEsMiAmigoInvisibleWeb.Locale.url_for(locale, "/chats"),
        tag: "push-test",
        silent: false
      }
    end)
  end

  defp reason_class({:http, status}), do: "http #{status}"
  defp reason_class(%{__struct__: module}), do: inspect(module)
  defp reason_class(other) when is_atom(other), do: inspect(other)
  defp reason_class(_other), do: "error"
end
