defmodule QuienEsMiAmigoInvisible.Notifications do
  @moduledoc """
  Entrega del outbox de notificaciones por email (SPEC sección 11).

  El dominio (`QuienEsMiAmigoInvisible.Groups`) **encola** filas
  `Groups.Notification` dentro de sus propias transacciones de negocio;
  este módulo es el lado *consumer* del outbox:

    * `enqueue_reminders/1` — produce los recordatorios de entrega
      (delega en `Groups.enqueue_exchange_reminders/1`, que bloquea la
      fila del grupo, usa `reminder_sent_on` y deduplica por
      receptor+fecha en el `dedup_key`).
    * `deliver_pending/1` — reclama un lote de filas pendientes con
      `FOR UPDATE SKIP LOCKED`, re-verifica la elegibilidad contra el
      estado vigente y envía el email vía Swoosh.
    * `drain/0` — repite lotes hasta vaciar el outbox (smoke test y tick
      del worker).

  ## Semántica de entrega: at-least-once

  Cada candidato se procesa en su **propia transacción** y el envío SMTP
  ocurre dentro de ella. Si el proceso muere tras entregar en SMTP pero
  antes del commit, la fila sigue pendiente y el email se reenvía en el
  siguiente intento: duplicado posible, pérdida no. Los locks se
  mantienen solo durante el envío de **un** email, nunca de todo el
  lote. Ver `docs/NOTIFICATIONS.md`.

  ## Orden de locks (serialización con el dominio, sin deadlocks)

  El dominio muta membresías/grupos siempre bloqueando antes la fila del
  grupo (`SELECT ... FOR UPDATE`). La entrega usa el mismo orden en cada
  transacción de candidato: **grupo primero** y **notificación después**
  (`FOR UPDATE SKIP LOCKED`), re-verificando `delivered_at`, backoff y
  `attempts` bajo el lock. Así, un abandono/cancelación concurrente o
  hace commit antes de la re-verificación (la fila se suprime) o espera
  a que el email termine (el receptor seguía siendo miembro al enviar).

  El grupo se bloquea en modo compartido (`FOR SHARE`): basta para
  excluir esas mutaciones y no frena los chats del grupo (que también lo
  toman compartido) mientras dura el envío SMTP.

  ## Elegibilidad re-verificada antes de cada envío

    * `invitation`: membresía `pendiente` y grupo `invitando`.
    * `drawn`, `reassigned`, `reminder`: membresía `aceptada`, grupo
      `sorteado` y no archivado; el recordatorio además exige que la
      fecha vigente del grupo siga siendo la fecha de la fila (con
      `date_enabled`), que la entrega no haya pasado y usa el lugar
      vigente del grupo, no el del payload.

  Quien salió, fue expulsado o canceló no recibe email: su fila se
  marca terminal (`delivered_at`) sin enviar y deja de ser elegible.
  """

  import Ecto.Query
  import Swoosh.Email, except: [from: 2]

  use Gettext, backend: QuienEsMiAmigoInvisibleWeb.Gettext

  require Logger

  alias QuienEsMiAmigoInvisible.Accounts.User
  alias QuienEsMiAmigoInvisible.Groups.Group
  alias QuienEsMiAmigoInvisible.Groups.Membership
  alias QuienEsMiAmigoInvisible.Groups.Notification
  alias QuienEsMiAmigoInvisible.Mail
  alias QuienEsMiAmigoInvisible.Mailer
  alias QuienEsMiAmigoInvisible.Repo

  @backend QuienEsMiAmigoInvisibleWeb.Gettext

  @batch_size 100
  @max_attempts 5
  @base_backoff_seconds 30
  @max_drain_rounds 200

  ### ------------------------------------------------------------------ ###
  ###  API pública (smoke test / worker)                                  ###
  ### ------------------------------------------------------------------ ###

  @doc """
  Produce los recordatorios de entrega pendientes para `today` (UTC).

  Delega en `Groups.enqueue_exchange_reminders/1`: recordatorio a 3 días
  vista y el mismo día de la entrega (mínimo 1), idempotente por
  `dedup_key` receptor+fecha y con el grupo bloqueado para no chocar con
  las mutaciones del dominio.
  """
  def enqueue_reminders(today \\ Date.utc_today()) do
    QuienEsMiAmigoInvisible.Groups.enqueue_exchange_reminders(today)
  end

  @doc """
  Procesa **un lote** de notificaciones pendientes y devuelve el resumen
  `%{processed: n, delivered: n, skipped: n, failed: n}`.

  Los candidatos se pre-seleccionan sin lock (orden determinista) y cada
  uno se procesa en su **propia transacción**: primero se bloquea la fila
  del grupo (`FOR SHARE`, en el mismo orden que usa el dominio) y
  después se reclama la fila con `FOR UPDATE SKIP LOCKED`, re-verificando
  `delivered_at`, `attempts` y backoff bajo el lock. Dos workers nunca
  envían la misma fila; las no elegibles se marcan terminales sin enviar
  (`skipped`); los fallos de SMTP incrementan `attempts` con backoff
  exponencial en `updated_at` y la fila permanece pendiente. Ningún lock
  de lote se mantiene durante el SMTP.
  """
  def deliver_pending(limit \\ @batch_size) when is_integer(limit) and limit > 0 do
    limit
    |> candidate_ids()
    |> Enum.reduce(empty_summary(), &process_candidate/2)
  end

  @doc """
  Repite `deliver_pending/1` hasta que no queden filas elegibles.

  Termina de forma natural: cada fila procesada se entrega, se suprime o
  queda bloqueada por backoff (`attempts > 0` exige esperar), así que un
  lote nunca se reclama dos veces en el mismo drain.
  """
  def drain do
    do_drain(0, empty_summary())
  end

  @doc """
  Número de notificaciones pendientes de entrega (incluidas las que
  esperan backoff). Útil para smoke tests.
  """
  def pending_count do
    Repo.one(from n in Notification, where: is_nil(n.delivered_at), select: count(n.id))
  end

  ### ------------------------------------------------------------------ ###
  ###  Ciclo interno de entrega                                           ###
  ### ------------------------------------------------------------------ ###

  defp do_drain(rounds, acc) when rounds >= @max_drain_rounds do
    Logger.warning("notifications drain cortado tras #{rounds} rondas")
    {:ok, acc}
  end

  defp do_drain(rounds, acc) do
    summary = deliver_pending()

    if summary.processed == 0 do
      {:ok, acc}
    else
      do_drain(rounds + 1, merge_summaries(acc, summary))
    end
  end

  defp empty_summary, do: %{processed: 0, delivered: 0, skipped: 0, failed: 0}

  defp merge_summaries(a, b) do
    Map.new(a, fn {key, value} -> {key, value + Map.fetch!(b, key)} end)
  end

  # Pre-selección de candidatos SIN lock: solo ids en orden determinista.
  # El claim real (con re-verificación) ocurre dentro de la transacción de
  # cada candidato; un id que otro worker haya finalizado mientras tanto
  # simplemente se descarta en el claim.
  defp candidate_ids(limit) do
    Notification
    |> claimable()
    |> order_by([n], asc: n.inserted_at, asc: n.id)
    |> limit(^limit)
    |> select([n], n.id)
    |> Repo.all()
  end

  defp process_candidate(id, summary) do
    {:ok, outcome} = Repo.transaction(fn -> deliver_claimed(id) end)
    accumulate(outcome, summary)
  end

  defp accumulate(:not_claimed, summary), do: summary

  defp accumulate(outcome, summary) when outcome in ~w(delivered skipped failed)a do
    summary = %{summary | processed: summary.processed + 1}

    case outcome do
      :delivered -> %{summary | delivered: summary.delivered + 1}
      :skipped -> %{summary | skipped: summary.skipped + 1}
      :failed -> %{summary | failed: summary.failed + 1}
    end
  end

  # Cuerpo de la transacción de UN candidato. Orden de locks obligatorio
  # (mismo que el dominio): grupo `FOR SHARE` primero, notificación
  # `FOR UPDATE SKIP LOCKED` después. La membresía se re-consulta con el
  # grupo ya bloqueado, así un abandono/cancelación concurrente o hizo
  # commit antes de la re-verificación (fila suprimida) o espera al
  # commit de este envío.
  defp deliver_claimed(id) do
    group_id =
      case Repo.get(Notification, id) do
        %Notification{group_id: group_id} -> group_id
        nil -> nil
      end

    group = group_id && lock_group(group_id)

    # Claim bajo lock con re-verificación completa: otro worker puede
    # haber entregado la fila mientras esperábamos el lock del grupo.
    # El filtro de backoff usa `updated_at`: un intento fallido bloquea
    # la fila 30s * 2^attempts.
    notification = claim_notification(id)

    cond do
      is_nil(notification) ->
        :not_claimed

      group == nil ->
        # Fila huérfana (borrado en cascada): terminal sin enviar.
        Repo.update!(Notification.delivered_changeset(notification))
        :skipped

      true ->
        membership = Repo.get(Membership, notification.membership_id)

        cond do
          membership == nil ->
            Repo.update!(Notification.delivered_changeset(notification))
            :skipped

          not eligible?(notification, group, membership) ->
            Repo.update!(Notification.delivered_changeset(notification))
            :skipped

          true ->
            case deliver_email(notification, group, membership) do
              {:ok, _metadata} ->
                Repo.update!(Notification.delivered_changeset(notification))
                :delivered

              {:error, reason} ->
                register_failure(notification, reason)
                :failed
            end
        end
    end
  end

  defp lock_group(group_id) do
    Repo.one(from g in Group, where: g.id == ^group_id, lock: "FOR SHARE")
  end

  defp claim_notification(id) do
    Notification
    |> claimable()
    |> where([n], n.id == ^id)
    |> lock("FOR UPDATE SKIP LOCKED")
    |> Repo.one()
  end

  # Filtro compartido de reclamabilidad (persistido solo con campos del
  # schema: `attempts` + `updated_at`).
  defp claimable(query) do
    base_backoff = @base_backoff_seconds
    max_attempts = @max_attempts

    where(
      query,
      [n],
      is_nil(n.delivered_at) and n.attempts < ^max_attempts and
        fragment(
          "(? = 0 OR ? < now() - (interval '1 second' * (?::double precision * power(2, ?::double precision))))",
          n.attempts,
          n.updated_at,
          ^base_backoff,
          n.attempts
        )
    )
  end

  # Reconsulta de elegibilidad contra el estado vigente (SPEC 11 + regla
  # "no enviar a salidos/cancelados"). Se ejecuta con el grupo ya
  # bloqueado, dentro de la misma transacción del envío.
  defp eligible?(%Notification{kind: "invitation"}, %Group{status: "invitando"}, %Membership{
         status: "pendiente"
       }) do
    true
  end

  defp eligible?(
         %Notification{kind: kind} = notification,
         %Group{} = group,
         %Membership{} =
           membership
       )
       when kind in ~w(drawn reassigned reminder) do
    group.status == "sorteado" and is_nil(group.archived_at) and membership.status == "aceptada" and
      reminder_date_still_valid?(kind, notification, group)
  end

  defp eligible?(_notification, _group, _membership), do: false

  # El recordatorio solo sale si el grupo sigue teniendo la fecha
  # habilitada (`date_enabled`) y la fecha vigente del grupo sigue siendo
  # la fecha de la fila (un cambio de fecha suprime los avisos caducos y
  # permite uno nuevo por la nueva fecha) y la entrega no ha pasado. El
  # lugar del email se toma siempre del grupo vigente (ver
  # `reminder_email/3`), nunca del payload.
  defp reminder_date_still_valid?("reminder", notification, %Group{} = group) do
    case parse_date(notification.payload["exchange_date"]) do
      %Date{} = reminder_date ->
        group.date_enabled and group.exchange_date == reminder_date and
          not Date.after?(Date.utc_today(), reminder_date)

      nil ->
        false
    end
  end

  defp reminder_date_still_valid?(_kind, _notification, _group), do: true

  defp register_failure(notification, reason) do
    updated = Repo.update!(Notification.attempted_changeset(notification))

    # Nunca se loguea el cuerpo del email, el destinatario ni secretos:
    # solo id, kind y una clase de razón segura (el texto crudo del
    # adapter o de la excepción puede contener correos/credenciales).
    if updated.attempts >= @max_attempts do
      Logger.warning(
        "notification #{notification.id} (#{notification.kind}) agotó #{@max_attempts} intentos, se abandona"
      )
    else
      Logger.warning(
        "notification #{notification.id} (#{notification.kind}) intento #{updated.attempts} fallido: #{reason_class(reason)}"
      )
    end
  end

  # Clase de razón segura para logs: átomos y módulos de excepción son
  # inocuos; binarios, mapas o structs del adapter pueden filtrar
  # correos o credenciales, así que se colapsan a `:unclassified`.
  defp reason_class(reason) when is_atom(reason), do: inspect(reason)
  defp reason_class(%{__struct__: module}) when is_atom(module), do: inspect(module)
  defp reason_class(_other), do: ":unclassified"

  ### ------------------------------------------------------------------ ###
  ###  Envío y construcción del email                                     ###
  ### ------------------------------------------------------------------ ###

  defp deliver_email(notification, group, membership) do
    email = build_email(notification, group, membership)

    Mailer.deliver(email)
  rescue
    exception ->
      # Un adapter que reviente (p.ej. gen_smtp) no debe tumbar el lote:
      # se registra como intento fallido y se continúa. El mensaje de la
      # excepción puede filtrar correos o credenciales: solo se loguea
      # id, kind y la clase (módulo) de la excepción.
      Logger.warning(
        "notification #{notification.id} (#{notification.kind}) lanzó " <>
          inspect(exception.__struct__)
      )

      {:error, :delivery_exception}
  end

  defp build_email(notification, group, membership) do
    # El idioma del email es el del grupo (el del dominio donde su
    # organizador lo creó): se fija el locale del proceso durante la
    # composición —subject, párrafos y plantilla Mail leen gettext— y se
    # restaura al terminar.
    with_group_locale(group, fn ->
      email =
        new()
        |> to(recipient_email(notification, membership))
        |> Swoosh.Email.from(Mail.from(group.locale))

      case notification.kind do
        "invitation" -> invitation_email(email, notification, group)
        "drawn" -> drawn_email(email, notification, group)
        "reassigned" -> reassigned_email(email, notification, group)
        "reminder" -> reminder_email(email, notification, group)
      end
    end)
  end

  defp with_group_locale(%Group{} = group, fun) do
    previous = Gettext.get_locale(@backend)
    Gettext.put_locale(@backend, group.locale || "es")

    try do
      fun.()
    after
      Gettext.put_locale(@backend, previous)
    end
  end

  # Identidad de entrega: la invitación va SIEMPRE al email invitado
  # (la membresía sigue pendiente, sin cuenta vinculada); los kinds de
  # miembros aceptados (drawn/reassigned/reminder) van al email ACTUAL
  # de la cuenta vinculada por `user_id` — el usuario pudo cambiar su
  # email confirmado tras aceptar y `membership.email` es solo el
  # histórico de la invitación. Sin cuenta vinculada se cae al histórico
  # (membresías de fixtures sin user_id).
  defp recipient_email(%Notification{kind: "invitation"}, %Membership{} = membership) do
    membership.email
  end

  defp recipient_email(%Notification{kind: kind}, %Membership{} = membership)
       when kind in ~w(drawn reassigned reminder) do
    if membership.user_id do
      Repo.one(from u in User, where: u.id == ^membership.user_id, select: u.email) ||
        membership.email
    else
      membership.email
    end
  end

  defp group_url(%Group{} = group),
    do: QuienEsMiAmigoInvisibleWeb.Locale.url_for(group.locale, "/groups/" <> group.id)

  defp payload(notification), do: notification.payload || %{}

  defp group_name(notification, %Group{} = group) do
    payload(notification)["group_name"] || group.name
  end

  defp mode_label("clasica"), do: gettext("clásica")
  defp mode_label("ciega"), do: gettext("ciega por colores")
  defp mode_label(other), do: other

  # Fecha larga en el idioma del proceso (fijado por with_group_locale):
  # "22 de diciembre de 2026" / "December 22, 2026".
  defp format_date(%Date{} = date) do
    month = Enum.at(month_names(), date.month - 1)

    if Gettext.get_locale(@backend) == "en" do
      "#{month} #{date.day}, #{date.year}"
    else
      "#{date.day} #{gettext("de")} #{month} #{gettext("de")} #{date.year}"
    end
  end

  defp month_names do
    [
      gettext("enero"),
      gettext("febrero"),
      gettext("marzo"),
      gettext("abril"),
      gettext("mayo"),
      gettext("junio"),
      gettext("julio"),
      gettext("agosto"),
      gettext("septiembre"),
      gettext("octubre"),
      gettext("noviembre"),
      gettext("diciembre")
    ]
  end

  defp parse_date(nil), do: nil

  defp parse_date(iso) when is_binary(iso) do
    case Date.from_iso8601(iso) do
      {:ok, date} -> date
      _error -> nil
    end
  end

  # Los textos nunca incluyen nombres, colores ni emails de terceros, ni
  # nada del mapa del sorteo: solo datos del grupo y del propio receptor.
  defp invitation_email(email, notification, group) do
    data = payload(notification)
    inviter = data["inviter_name"] || gettext("El creador del grupo")
    mode = data["mode"] || group.mode
    name = group_name(notification, group)

    mode_hint =
      case mode do
        "ciega" -> gettext("Nadie sabrá a quién regala: se juega con colores secretos.")
        _other -> gettext("Cada persona verá el nombre de a quién regala.")
      end

    Mail.compose(email, %{
      subject: gettext("Invitación a un Amigo Invisible: %{name}", name: name),
      preheader:
        gettext("%{inviter} te ha invitado a \"%{name}\". Acepta y entra en el sorteo.",
          inviter: inviter,
          name: name
        ),
      headline: gettext("Te han invitado."),
      paragraphs: [
        gettext("Hola:"),
        gettext("%{inviter} te ha invitado al grupo \"%{name}\" de Amigo Invisible.",
          inviter: inviter,
          name: name
        )
      ],
      ticket: %{
        title: name,
        lines: [
          {gettext("Invita"), inviter},
          {gettext("Modalidad"), mode_label(mode)},
          {gettext("Cómo se juega"), mode_hint}
        ]
      },
      cta: {gettext("Ver la invitación"), group_url(group)},
      notes: [
        gettext(
          "Entra con este mismo email (o crea tu cuenta con él) y la invitación te estará esperando."
        ),
        gettext("Si no esperabas este correo, ignóralo.")
      ]
    })
  end

  defp drawn_email(email, notification, group) do
    mode = payload(notification)["mode"] || group.mode
    name = group_name(notification, group)

    {reveal, secret_label, cta} =
      case mode do
        "ciega" ->
          {gettext("tu color destino"), gettext("Tu color destino es"), gettext("Ver mi color")}

        _other ->
          {gettext("a quién te toca regalar"), gettext("Te ha tocado regalar a"),
           gettext("Descubrir a quién regalo")}
      end

    Mail.compose(email, %{
      subject: gettext("¡Sorteo hecho en %{name}!", name: name),
      preheader: gettext("Ya puedes entrar a ver %{reveal}. Solo tú lo ves.", reveal: reveal),
      headline: gettext("¡Sorteo hecho!"),
      paragraphs: [
        gettext("Hola:"),
        gettext(
          "El sorteo de \"%{name}\" ya está hecho. Entra a ver %{reveal} y habla con tu amigo invisible por el chat anónimo.",
          name: name,
          reveal: reveal
        )
      ],
      ticket: %{title: name, lines: [{:secret, secret_label}]},
      cta: {cta, group_url(group)},
      notes: [gettext("Solo tú ves tu asignación. No la reenvíes: el secreto es el juego.")]
    })
  end

  defp reassigned_email(email, notification, group) do
    name = group_name(notification, group)

    Mail.compose(email, %{
      subject: gettext("Tu asignación en %{name} ha cambiado", name: name),
      preheader: gettext("Alguien se ha bajado y la cadena se ha reparado."),
      headline: gettext("La cadena se ha reparado."),
      paragraphs: [
        gettext("Hola:"),
        gettext(
          "Alguien abandonó el grupo \"%{name}\" y el sorteo se ha reparado sin repetirlo. Tu conversación anónima se ha reasignado: entra para verla.",
          name: name
        )
      ],
      cta: {gettext("Ver mi conversación"), group_url(group)},
      notes: [gettext("El anonimato se mantiene: nadie sabe más de lo que debe.")]
    })
  end

  # Fecha y lugar SIEMPRE del grupo vigente (no del payload): si el
  # creador cambia el lugar con la misma fecha, el recordatorio sale con
  # el lugar nuevo; la elegibilidad ya garantizó que la fecha del
  # payload coincide con la vigente.
  defp reminder_email(email, notification, group) do
    data = payload(notification)
    name = group_name(notification, group)
    formatted = format_date(group.exchange_date)

    lines =
      [{gettext("Fecha"), formatted}] ++
        if(group.exchange_place, do: [{gettext("Lugar"), group.exchange_place}], else: [])

    content =
      case data["phase"] do
        "same_day" ->
          %{
            subject: gettext("¡Hoy es la entrega de %{name}!", name: name),
            preheader: gettext("Hoy se abren los regalos. Que no se te olvide el tuyo."),
            headline: gettext("¡Hoy es el día!"),
            paragraphs: [
              gettext("Hola:"),
              gettext(
                "La entrega de \"%{name}\" es hoy, %{date}. Repasa los detalles y lleva tu regalo bien etiquetado.",
                name: name,
                date: formatted
              )
            ],
            cta: {gettext("Ver los detalles"), group_url(group)}
          }

        _other ->
          %{
            subject:
              gettext("Recordatorio: la entrega de %{name} es el %{date}",
                name: name,
                date: formatted
              ),
            preheader: gettext("Quedan pocos días para la entrega. ¿Tienes ya el regalo?"),
            headline: gettext("Se acerca la entrega."),
            paragraphs: [
              gettext("Hola:"),
              gettext(
                "La entrega de \"%{name}\" será el %{date}. Aún estás a tiempo de afinar el regalo: pide las últimas pistas por el chat.",
                name: name,
                date: formatted
              )
            ],
            cta: {gettext("Repasar los detalles"), group_url(group)}
          }
      end

    Mail.compose(email, Map.put(content, :ticket, %{title: name, lines: lines}))
  end
end
