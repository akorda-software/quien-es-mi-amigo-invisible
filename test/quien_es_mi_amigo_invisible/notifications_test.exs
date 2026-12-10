defmodule QuienEsMiAmigoInvisible.NotificationsTest do
  use QuienEsMiAmigoInvisible.DataCase, async: false

  alias Ecto.Changeset
  alias QuienEsMiAmigoInvisible.Accounts.Scope
  alias QuienEsMiAmigoInvisible.Accounts.User
  alias QuienEsMiAmigoInvisible.AccountsFixtures
  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisible.Groups.Group
  alias QuienEsMiAmigoInvisible.Groups.Membership
  alias QuienEsMiAmigoInvisible.Groups.Notification
  alias QuienEsMiAmigoInvisible.Notifications
  alias QuienEsMiAmigoInvisible.Repo

  # Adapter fake de error: devuelve {:error, reason} como haría un SMTP caído.
  defmodule FailingAdapter do
    use Swoosh.Adapter

    def deliver(_email, _config), do: {:error, :smtp_unavailable}
  end

  # Adapter fake que revienta (p.ej. gen_smtp lanzando excepción).
  defmodule RaisingAdapter do
    use Swoosh.Adapter

    def deliver(_email, _config), do: raise("smtp explotó")
  end

  # Adapter que bloquea dentro del "SMTP" hasta que el test lo libera:
  # simula un envío lento para ejercitar los locks reales de la entrega.
  defmodule BlockingAdapter do
    use Swoosh.Adapter

    def deliver(_email, config) do
      send(config[:test_pid], {:adapter_entered, self()})

      receive do
        {:release, reply} -> reply
      end
    end
  end

  # Adapter que falla solo para el destinatario marcado en `:fail_to`:
  # permite mezclar éxito y fallo en el mismo lote de forma determinista.
  # Informa de cada envío con `{:sent_to, email}` al proceso de test.
  defmodule FlakyByRecipientAdapter do
    use Swoosh.Adapter

    def deliver(email, config) do
      recipient = email.to |> List.first() |> elem(1)

      if recipient == config[:fail_to] do
        {:error, :smtp_unavailable}
      else
        send(config[:test_pid], {:sent_to, recipient})
        {:ok, %{id: System.unique_integer()}}
      end
    end
  end

  defp with_mailer_adapter(adapter, fun) do
    original = Application.get_env(:quien_es_mi_amigo_invisible, QuienEsMiAmigoInvisible.Mailer)

    Application.put_env(
      :quien_es_mi_amigo_invisible,
      QuienEsMiAmigoInvisible.Mailer,
      adapter: adapter
    )

    try do
      fun.()
    after
      Application.put_env(
        :quien_es_mi_amigo_invisible,
        QuienEsMiAmigoInvisible.Mailer,
        original
      )
    end
  end

  defp with_mailer_config(config, fun) do
    original = Application.get_env(:quien_es_mi_amigo_invisible, QuienEsMiAmigoInvisible.Mailer)

    Application.put_env(:quien_es_mi_amigo_invisible, QuienEsMiAmigoInvisible.Mailer, config)

    try do
      fun.()
    after
      Application.put_env(
        :quien_es_mi_amigo_invisible,
        QuienEsMiAmigoInvisible.Mailer,
        original
      )
    end
  end

  defp with_mail_from(value, fun) do
    original = Application.get_env(:quien_es_mi_amigo_invisible, :mail_from)
    Application.put_env(:quien_es_mi_amigo_invisible, :mail_from, value)

    try do
      fun.()
    after
      Application.put_env(:quien_es_mi_amigo_invisible, :mail_from, original)
    end
  end

  ### ------------------------------------------------------------------ ###
  ###  Fixtures directos sobre los schemas (el encolado es del dominio)   ###
  ### ------------------------------------------------------------------ ###

  defp group_fixture(attrs \\ %{}) do
    user = AccountsFixtures.user_fixture()

    # El fixture de cuenta deja un email de confirmación en el buzón del
    # proceso de test (Swoosh Test adapter); se descarta para no ensuciar
    # las aserciones de este módulo.
    delivered_emails()

    attrs =
      Map.merge(
        %{creator_user_id: user.id, name: "Fiesta Navidad", mode: "clasica", status: "invitando"},
        Map.new(attrs)
      )

    %Group{} |> Changeset.change(attrs) |> Repo.insert!()
  end

  defp membership_fixture(group, attrs \\ %{}) do
    attrs =
      Map.merge(
        %{
          group_id: group.id,
          email: "invitado-#{System.unique_integer([:positive])}@example.com",
          status: "pendiente"
        },
        Map.new(attrs)
      )

    %Membership{} |> Changeset.change(attrs) |> Repo.insert!()
  end

  # `name:` vincula la membresía a una cuenta con ese nombre visible (el
  # nombre se lee siempre de la cuenta, no de la membresía).
  defp accepted_membership(group, attrs \\ %{}) do
    {name, attrs} = attrs |> Map.new() |> Map.pop(:name)

    attrs
    |> Map.merge(%{status: "aceptada", joined_at: DateTime.utc_now(:second)})
    |> then(fn attrs ->
      if name, do: Map.put(attrs, :user_id, named_user(name).id), else: attrs
    end)
    |> then(&membership_fixture(group, &1))
  end

  defp named_user(name) do
    user = AccountsFixtures.user_fixture(%{name: name})
    # Descarta el email de confirmación del fixture de cuenta.
    delivered_emails()
    user
  end

  defp enqueue(group, membership, kind, payload) do
    %Notification{}
    |> Notification.changeset(%{
      group_id: group.id,
      membership_id: membership.id,
      kind: kind,
      dedup_key: "#{kind}:#{membership.id}:#{System.unique_integer([:positive])}",
      payload: payload
    })
    |> Repo.insert!()
  end

  defp reminder_row(group, membership, date, phase \\ "same_day") do
    enqueue(group, membership, "reminder", %{
      "group_name" => group.name,
      "exchange_date" => Date.to_iso8601(date),
      "exchange_place" => group.exchange_place,
      "phase" => phase
    })
  end

  defp delivered_emails do
    receive do
      {:email, %Swoosh.Email{} = email} -> [email | delivered_emails()]
    after
      0 -> []
    end
  end

  defp assert_no_email do
    assert [] == delivered_emails()
  end

  defp backdate!(notification, seconds) do
    notification
    |> Changeset.change(updated_at: DateTime.add(DateTime.utc_now(:second), -seconds))
    |> Repo.update!()
  end

  # Conexión real (sin transacción del sandbox) para tareas que deben
  # hacer commit de verdad y ejercitar locks entre conexiones.
  defp in_real_db_connection(fun) do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo, sandbox: false)

    try do
      fun.()
    after
      Ecto.Adapters.SQL.Sandbox.checkin(Repo)
    end
  end

  # Sonda determinista: intenta tomar el row lock NOWAIT. Si otra
  # transacción lo mantiene, Postgres responde :lock_not_available.
  defp nowait_probe(uuid, table) do
    Task.async(fn ->
      in_real_db_connection(fn ->
        try do
          {:ok, _} =
            Repo.transaction(fn ->
              Repo.query!("SELECT id FROM #{table} WHERE id = $1 FOR UPDATE NOWAIT", [uuid])
              :ok
            end)

          :lock_free
        rescue
          e in Postgrex.Error -> {:locked, e.postgres.code}
        end
      end)
    end)
    |> Task.await(5_000)
  end

  ### ------------------------------------------------------------------ ###
  ###  Entrega por kind                                                   ###
  ### ------------------------------------------------------------------ ###

  describe "deliver_pending/1 invitation" do
    test "entrega invitación con creador, grupo, modalidad y enlace al grupo" do
      group = group_fixture(%{mode: "ciega"})
      membership = membership_fixture(group)

      invitation =
        enqueue(group, membership, "invitation", %{
          "group_name" => group.name,
          "inviter_name" => "Ana",
          "mode" => "ciega"
        })

      summary = Notifications.deliver_pending()

      assert summary == %{processed: 1, delivered: 1, skipped: 0, failed: 0}

      assert [%Swoosh.Email{} = email] = delivered_emails()
      assert email.to == [{"", membership.email}]
      assert email.subject == "Invitación a un Amigo Invisible: #{group.name}"
      assert email.text_body =~ "Ana te ha invitado"
      assert email.text_body =~ group.name
      assert email.text_body =~ "ciega por colores"
      assert email.text_body =~ "/groups/#{group.id}"

      assert Repo.reload!(invitation).delivered_at
    end

    test "no revela datos de otros miembros en el cuerpo" do
      group = group_fixture()
      membership = membership_fixture(group)

      other =
        accepted_membership(group, %{name: "NombreAjeno", email: "ajeno@example.com"})

      enqueue(group, membership, "invitation", %{
        "group_name" => group.name,
        "inviter_name" => "Ana",
        "mode" => "clasica"
      })

      Notifications.deliver_pending()

      assert [%Swoosh.Email{} = email] = delivered_emails()
      refute email.text_body =~ "NombreAjeno"
      refute email.text_body =~ other.email
    end

    test "suprime si la membresía ya no está pendiente (aceptó/salió/expulsada)" do
      group = group_fixture()
      membership = accepted_membership(group)

      enqueue(group, membership, "invitation", %{
        "group_name" => group.name,
        "inviter_name" => "Ana",
        "mode" => "clasica"
      })

      summary = Notifications.deliver_pending()

      assert summary == %{processed: 1, delivered: 0, skipped: 1, failed: 0}
      assert_no_email()
    end

    test "suprime si el grupo se canceló antes del drenaje" do
      group = group_fixture(%{status: "cancelado"})
      membership = membership_fixture(group)

      enqueue(group, membership, "invitation", %{
        "group_name" => group.name,
        "inviter_name" => "Ana",
        "mode" => "clasica"
      })

      assert %{delivered: 0, skipped: 1} = Notifications.deliver_pending()
      assert_no_email()
    end
  end

  describe "deliver_pending/1 drawn y reassigned" do
    test "entrega drawn a membresía aceptada de grupo sorteado" do
      group = group_fixture(%{status: "sorteado"})
      membership = accepted_membership(group)

      enqueue(group, membership, "drawn", %{"group_name" => group.name, "mode" => "clasica"})

      assert %{delivered: 1} = Notifications.deliver_pending()

      assert [%Swoosh.Email{} = email] = delivered_emails()
      assert email.subject == "¡Sorteo hecho en #{group.name}!"
      assert email.text_body =~ "a quién te toca regalar"
      assert email.text_body =~ "/groups/#{group.id}"
    end

    test "drawn en ciego no incluye nombres de miembros" do
      group = group_fixture(%{status: "sorteado", mode: "ciega"})
      membership = accepted_membership(group, %{name: "Bruno Ciego"})
      _other = accepted_membership(group, %{name: "Carla Ajena"})

      enqueue(group, membership, "drawn", %{"group_name" => group.name, "mode" => "ciega"})

      assert %{delivered: 1} = Notifications.deliver_pending()

      assert [%Swoosh.Email{} = email] = delivered_emails()
      assert email.text_body =~ "tu color destino"
      refute email.text_body =~ "Carla Ajena"
      refute email.text_body =~ "Bruno Ciego"
    end

    test "entrega reassigned solo a su receptor y sin actores" do
      group = group_fixture(%{status: "sorteado"})
      recipient = accepted_membership(group)
      _leaver = accepted_membership(group, %{name: "Quien Se Fue"})

      enqueue(group, recipient, "reassigned", %{"group_name" => group.name})

      assert %{delivered: 1} = Notifications.deliver_pending()

      assert [email] = delivered_emails()
      assert email.to == [{"", recipient.email}]
      assert email.subject =~ "ha cambiado"
      assert email.text_body =~ "reasignado"
      refute email.text_body =~ "Quien Se Fue"
    end

    test "suprime drawn si la membresía salió o el grupo archivó" do
      group = group_fixture(%{status: "sorteado"})
      salido = accepted_membership(group)

      enqueue(group, salido, "drawn", %{"group_name" => group.name})

      archived_group =
        group_fixture(%{status: "sorteado", archived_at: DateTime.utc_now(:second)})

      archived_member = accepted_membership(archived_group)

      enqueue(archived_group, archived_member, "drawn", %{
        "group_name" => archived_group.name
      })

      salido |> Changeset.change(status: "salido") |> Repo.update!()

      assert %{delivered: 0, skipped: 2} = Notifications.deliver_pending()
      assert_no_email()
    end
  end

  ### ------------------------------------------------------------------ ###
  ###  Recordatorios                                                      ###
  ### ------------------------------------------------------------------ ###

  describe "enqueue_reminders/1" do
    test "produce un aviso por aceptado el mismo día, idempotente, y marca reminder_sent_on" do
      today = Date.utc_today()
      group = group_fixture(%{status: "sorteado", date_enabled: true, exchange_date: today})

      accepted_membership(group)
      accepted_membership(group)
      membership_fixture(group, %{status: "salido", joined_at: DateTime.utc_now(:second)})

      assert {:ok, 2} = Notifications.enqueue_reminders(today)
      assert {:ok, 0} = Notifications.enqueue_reminders(today)

      assert %{delivered: 2} = Notifications.deliver_pending()

      emails = delivered_emails()
      assert length(emails) == 2
      assert Enum.all?(emails, &(&1.subject =~ "Hoy es la entrega"))

      assert Repo.reload!(group).reminder_sent_on == today
    end

    test "produce el aviso a tres días vista" do
      today = Date.utc_today()

      group =
        group_fixture(%{
          status: "sorteado",
          date_enabled: true,
          exchange_date: Date.add(today, 3)
        })

      accepted_membership(group)

      assert {:ok, 1} = Notifications.enqueue_reminders(today)

      assert %{delivered: 1} = Notifications.deliver_pending()
      assert [email] = delivered_emails()
      assert email.subject =~ "Recordatorio: la entrega de #{group.name}"
    end

    test "cambiar la fecha permite un aviso nuevo y suprime el aviso caduco" do
      today = Date.utc_today()
      new_date = Date.add(today, 5)

      group =
        group_fixture(%{status: "sorteado", date_enabled: true, exchange_date: today})

      membership = accepted_membership(group)

      assert {:ok, 1} = Notifications.enqueue_reminders(today)

      # El creador mueve la fecha antes del drenaje: el aviso de hoy caduca.
      group |> Changeset.change(exchange_date: new_date) |> Repo.update!()

      assert %{delivered: 0, skipped: 1} = Notifications.deliver_pending()
      assert_no_email()

      # El día de la nueva fecha se produce (y entrega) un aviso nuevo.
      assert {:ok, 1} = Notifications.enqueue_reminders(new_date)
      assert %{delivered: 1, failed: 0} = Notifications.deliver_pending()

      assert [email] = delivered_emails()
      assert email.to == [{"", membership.email}]
    end

    test "suprime el recordatorio si la fecha ya pasó" do
      yesterday = Date.add(Date.utc_today(), -1)

      group =
        group_fixture(%{status: "sorteado", date_enabled: true, exchange_date: yesterday})

      membership = accepted_membership(group)
      reminder_row(group, membership, yesterday)

      assert %{delivered: 0, skipped: 1} = Notifications.deliver_pending()
      assert_no_email()
    end
  end

  describe "elegibilidad del recordatorio contra estado vigente" do
    test "suprime si el grupo deshabilitó la fecha (date_enabled false)" do
      today = Date.utc_today()

      group = group_fixture(%{status: "sorteado", date_enabled: true, exchange_date: today})
      membership = accepted_membership(group)
      reminder_row(group, membership, today)

      # El creador deshabilita la fecha antes del drenaje.
      group |> Changeset.change(date_enabled: false) |> Repo.update!()

      assert %{processed: 1, delivered: 0, skipped: 1} = Notifications.deliver_pending()
      assert Repo.reload!(membership) != nil
      assert_no_email()
    end

    test "usa el lugar vigente del grupo, no el del payload" do
      today = Date.utc_today()

      group =
        group_fixture(%{
          status: "sorteado",
          date_enabled: true,
          exchange_date: today,
          exchange_place: "Lugar Antiguo"
        })

      membership = accepted_membership(group)
      reminder_row(group, membership, today)

      # El creador cambia el lugar (misma fecha) antes del drenaje.
      group |> Changeset.change(exchange_place: "Lugar Nuevo") |> Repo.update!()

      assert %{delivered: 1} = Notifications.deliver_pending()

      assert [email] = delivered_emails()
      assert email.text_body =~ "Lugar Nuevo"
      refute email.text_body =~ "Lugar Antiguo"
    end
  end

  ### ------------------------------------------------------------------ ###
  ###  Idempotencia, fallos y reintentos                                  ###
  ### ------------------------------------------------------------------ ###

  describe "idempotencia de entrega" do
    test "un segundo deliver_pending no reenvía ni reprocesa" do
      group = group_fixture(%{status: "sorteado"})

      accepted_membership(group)
      |> then(&enqueue(group, &1, "drawn", %{"group_name" => group.name}))

      assert %{delivered: 1} = Notifications.deliver_pending()

      assert Notifications.deliver_pending() == %{
               processed: 0,
               delivered: 0,
               skipped: 0,
               failed: 0
             }

      assert Notifications.pending_count() == 0
      assert length(delivered_emails()) == 1
    end

    test "drain/0 vacía el outbox completo en lotes" do
      group = group_fixture(%{status: "sorteado"})

      for _ <- 1..3 do
        membership = accepted_membership(group)
        enqueue(group, membership, "drawn", %{"group_name" => group.name})
      end

      assert {:ok, %{delivered: 3, processed: 3}} = Notifications.drain()
      assert Notifications.pending_count() == 0
      assert length(delivered_emails()) == 3
    end
  end

  describe "fallos de SMTP" do
    test "error del adapter: incrementa attempts sin perder la fila" do
      group = group_fixture(%{status: "sorteado"})
      membership = accepted_membership(group)

      notification = enqueue(group, membership, "drawn", %{"group_name" => group.name})

      with_mailer_adapter(FailingAdapter, fn ->
        assert %{delivered: 0, failed: 1} = Notifications.deliver_pending()
      end)

      row = Repo.reload!(notification)
      refute row.delivered_at
      assert row.attempts == 1
      assert_no_email()

      # Backoff persistido: un reintento inmediato no la reclama.
      assert Notifications.deliver_pending() == %{
               processed: 0,
               delivered: 0,
               skipped: 0,
               failed: 0
             }

      # Con backoff vencido y adapter sano, la fila se entrega.
      backdate!(row, 3600)
      assert %{delivered: 1} = Notifications.deliver_pending()
      assert Repo.reload!(notification).delivered_at
      assert [_email] = delivered_emails()
    end

    test "excepción del adapter: cuenta como intento fallido sin tumbar el lote" do
      group = group_fixture(%{status: "sorteado"})
      membership = accepted_membership(group)
      other = accepted_membership(group)

      notification = enqueue(group, membership, "drawn", %{"group_name" => group.name})

      other_notification =
        enqueue(group, other, "reassigned", %{"group_name" => group.name})

      with_mailer_adapter(RaisingAdapter, fn ->
        summary = Notifications.deliver_pending()
        assert summary.failed == 2
        assert summary.processed == 2
      end)

      refute Repo.reload!(notification).delivered_at
      assert Repo.reload!(notification).attempts == 1
      refute Repo.reload!(other_notification).delivered_at
      assert Repo.reload!(other_notification).attempts == 1
      assert_no_email()
    end

    test "agota reintentos y abandona la fila (dead-letter)" do
      group = group_fixture(%{status: "sorteado"})
      membership = accepted_membership(group)

      notification = enqueue(group, membership, "drawn", %{"group_name" => group.name})

      notification
      |> Changeset.change(attempts: 4)
      |> Repo.update!()
      |> backdate!(3600)

      with_mailer_adapter(FailingAdapter, fn ->
        assert %{failed: 1, delivered: 0} = Notifications.deliver_pending()
      end)

      assert Repo.reload!(notification).attempts == 5

      # attempts == max la excluye de futuros reclamos aunque venza el backoff.
      row = Repo.reload!(notification)
      backdate!(row, 100_000)

      assert Notifications.deliver_pending() == %{
               processed: 0,
               delivered: 0,
               skipped: 0,
               failed: 0
             }

      assert Notifications.pending_count() == 1
    end
  end

  describe "transacción por candidato (sin locks de lote)" do
    test "el fallo de un candidato no deshace la entrega de otro" do
      group = group_fixture(%{status: "sorteado"})
      ok_member = accepted_membership(group)
      fail_member = accepted_membership(group)

      ok_notification = enqueue(group, ok_member, "drawn", %{"group_name" => group.name})

      fail_notification = enqueue(group, fail_member, "drawn", %{"group_name" => group.name})

      with_mailer_config(
        [adapter: FlakyByRecipientAdapter, fail_to: fail_member.email, test_pid: self()],
        fn ->
          assert %{processed: 2, delivered: 1, failed: 1} = Notifications.deliver_pending()
        end
      )

      assert Repo.reload!(ok_notification).delivered_at
      assert Repo.reload!(fail_notification).attempts == 1
      refute Repo.reload!(fail_notification).delivered_at

      assert_received {:sent_to, recipient}
      assert recipient == ok_member.email
      fail_email = fail_member.email
      refute_received {:sent_to, ^fail_email}
    end
  end

  # Concurrencia real entre conexiones con commit (sandbox: false): el
  # adapter bloqueado con receive simula un SMTP lento y las sondas
  # NOWAIT verifican los locks sin esperas temporales.
  describe "serialización con el dominio (locks reales)" do
    test "la entrega bloquea grupo y notificación durante el SMTP; la cancelación espera y luego suprime el reintento" do
      parent = self()

      # Conexión con commit real para los fixtures: las tareas con
      # conexiones propias deben ver las filas.
      owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, sandbox: false)
      Ecto.Adapters.SQL.Sandbox.allow(Repo, owner, self())

      group = group_fixture(%{status: "invitando"})
      creator = Repo.get!(User, group.creator_user_id)
      membership = membership_fixture(group)

      notification =
        enqueue(group, membership, "invitation", %{
          "group_name" => group.name,
          "inviter_name" => "Ana",
          "mode" => "clasica"
        })

      # Mundo con commit real: la limpieza es manual, en cascada desde el
      # usuario creador (borra grupo → membresías → notificaciones).
      on_exit(fn ->
        cleanup_owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, sandbox: false)
        Ecto.Adapters.SQL.Sandbox.allow(Repo, cleanup_owner, self())

        try do
          Repo.delete_all(from u in User, where: u.id == ^creator.id)
        after
          Ecto.Adapters.SQL.Sandbox.stop_owner(cleanup_owner)
          Ecto.Adapters.SQL.Sandbox.stop_owner(owner)
        end
      end)

      # El buzón trae confirmaciones de los fixtures de cuentas.
      delivered_emails()

      with_mailer_config([adapter: BlockingAdapter, test_pid: parent], fn ->
        deliverer =
          Task.async(fn ->
            in_real_db_connection(fn ->
              summary = Notifications.deliver_pending()
              send(parent, {:deliver_done, summary})
            end)

            :ok
          end)

        # La entrega está dentro del "SMTP": mantiene los locks en curso.
        assert_receive {:adapter_entered, blocked_pid}, 5_000

        assert {:locked, :lock_not_available} =
                 nowait_probe(Ecto.UUID.dump!(group.id), "groups")

        assert {:locked, :lock_not_available} =
                 nowait_probe(Ecto.UUID.dump!(notification.id), "notifications")

        # La mutación del dominio (cancelación) intenta tomar el lock del
        # grupo: debe quedar esperando a que la entrega haga commit.
        cancelling =
          Task.async(fn ->
            in_real_db_connection(fn ->
              result = Groups.cancel_group(Scope.for_user(creator), group.id)
              send(parent, {:cancel_done, self()})
              result
            end)
          end)

        # Se libera el SMTP con error: commit del fallo, locks liberados
        # y solo entonces procede la cancelación.
        send(blocked_pid, {:release, {:error, :smtp_unavailable}})

        assert_receive {:deliver_done, summary}, 5_000
        assert summary == %{processed: 1, delivered: 0, skipped: 0, failed: 1}

        assert {:ok, _} = Task.await(cancelling, 5_000)
        :ok = Task.await(deliverer, 5_000)
      end)

      # La cancelación commit-eó después: grupo cancelado, invitación
      # caducada y la fila quedó pendiente con un intento.
      assert Repo.reload!(group).status == "cancelado"
      assert Repo.reload!(membership).status == "caducada"

      row = Repo.reload!(notification)
      assert row.attempts == 1
      refute row.delivered_at

      # Reintento con backoff vencido: la elegibilidad se re-verifica
      # bajo el lock del grupo y la fila se suprime sin enviar.
      backdate!(Repo.reload!(notification), 3600)

      assert Notifications.deliver_pending() == %{
               processed: 1,
               delivered: 0,
               skipped: 1,
               failed: 0
             }

      assert Repo.reload!(notification).delivered_at
      assert_no_email()
    end
  end

  ### ------------------------------------------------------------------ ###
  ###  Identidad de entrega (email actual vs email invitado)              ###
  ### ------------------------------------------------------------------ ###

  describe "identidad de entrega tras cambio de email confirmado" do
    test "drawn/reassigned/reminder van al email ACTUAL de la cuenta; invitation al invitado" do
      # El buzón trae la confirmación de la cuenta; se descarta.
      user = AccountsFixtures.user_fixture()
      delivered_emails()

      today = Date.utc_today()

      group =
        group_fixture(%{
          status: "sorteado",
          date_enabled: true,
          exchange_date: today,
          exchange_place: "Casa"
        })

      # Membresía aceptada vinculada a la cuenta; su email histórico es el
      # invitado (distinto del actual de la cuenta).
      membership =
        accepted_membership(group, %{
          user_id: user.id,
          email: "historico-#{System.unique_integer([:positive])}@example.com"
        })

      # La invitación (kind pendiente) exige grupo "invitando".
      inviting = group_fixture(%{status: "invitando"})
      pending = membership_fixture(inviting)

      historical = membership.email
      current = "actual-#{System.unique_integer([:positive])}@example.com"

      user |> Changeset.change(email: current) |> Repo.update!()

      enqueue(group, membership, "drawn", %{"group_name" => group.name})
      enqueue(group, membership, "reassigned", %{"group_name" => group.name})

      reminder_row(group, membership, today)

      enqueue(inviting, pending, "invitation", %{
        "group_name" => inviting.name,
        "inviter_name" => "Ana",
        "mode" => "clasica"
      })

      assert %{delivered: 4, failed: 0, skipped: 0} = Notifications.deliver_pending()

      emails = delivered_emails()
      assert length(emails) == 4

      recipients = Enum.map(emails, &elem(&1.to |> List.first(), 1))

      # Los kinds de aceptados resuelven el email ACTUAL de la cuenta
      # vinculada por user_id; el histórico ya no recibe nada.
      accepted_recipients = Enum.reject(recipients, &(&1 == pending.email))

      assert Enum.sort(accepted_recipients) == [current, current, current]
      assert current in recipients
      refute historical in recipients

      # La invitación (pendiente, sin cuenta) va al email invitado.
      assert pending.email in recipients
    end
  end

  ### ------------------------------------------------------------------ ###
  ###  Remitente                                                          ###
  ### ------------------------------------------------------------------ ###

  describe "mail_from" do
    test "por defecto usa no-reply del host con el nombre de auth" do
      with_mail_from(nil, fn ->
        group = group_fixture()
        membership = membership_fixture(group)

        enqueue(group, membership, "invitation", %{
          "group_name" => group.name,
          "inviter_name" => "Ana",
          "mode" => "clasica"
        })

        assert %{delivered: 1} = Notifications.deliver_pending()

        assert [%Swoosh.Email{from: from}] = delivered_emails()
        assert {"Quien es mi amigo invisible", "no-reply@localhost"} = from
      end)
    end

    test "usa :mail_from configurado cuando existe" do
      with_mail_from("notificaciones@example.com", fn ->
        group = group_fixture()
        membership = membership_fixture(group)

        enqueue(group, membership, "invitation", %{
          "group_name" => group.name,
          "inviter_name" => "Ana",
          "mode" => "clasica"
        })

        assert %{delivered: 1} = Notifications.deliver_pending()

        assert [
                 %Swoosh.Email{
                   from: {"Quien es mi amigo invisible", "notificaciones@example.com"}
                 }
               ] =
                 delivered_emails()
      end)
    end
  end

  ### ------------------------------------------------------------------ ###
  ###  Worker                                                             ###
  ### ------------------------------------------------------------------ ###

  describe "Notifications.Worker" do
    test "no está supervisado por el árbol de la app en :test" do
      # config/test.exs fija notifications_worker: false.
      refute Process.whereis(QuienEsMiAmigoInvisible.Notifications.Worker)
    end

    test "un tick produce recordatorios y drena el outbox" do
      worker =
        start_supervised!(
          {QuienEsMiAmigoInvisible.Notifications.Worker, tick: 60_000, initial_delay: 60_000}
        )

      Ecto.Adapters.SQL.Sandbox.allow(QuienEsMiAmigoInvisible.Repo, self(), worker)

      today = Date.utc_today()

      group = group_fixture(%{status: "sorteado", date_enabled: true, exchange_date: today})

      membership = accepted_membership(group)

      pending = enqueue(group, membership, "drawn", %{"group_name" => group.name})

      send(worker, :tick)
      _ = :sys.get_state(worker)

      assert Repo.reload!(pending).delivered_at
      assert Repo.reload!(group).reminder_sent_on == today

      assert [reminder] =
               Repo.all(
                 from n in Notification,
                   where: n.kind == "reminder" and not is_nil(n.delivered_at)
               )

      assert reminder.membership_id == membership.id
    end

    test "el tick sobrevive a un error de entrega sin morir" do
      worker =
        start_supervised!(
          {QuienEsMiAmigoInvisible.Notifications.Worker, tick: 60_000, initial_delay: 60_000}
        )

      Ecto.Adapters.SQL.Sandbox.allow(QuienEsMiAmigoInvisible.Repo, self(), worker)

      group = group_fixture(%{status: "sorteado"})
      membership = accepted_membership(group)

      pending = enqueue(group, membership, "drawn", %{"group_name" => group.name})

      with_mailer_adapter(FailingAdapter, fn ->
        send(worker, :tick)
        _ = :sys.get_state(worker)
      end)

      assert Process.alive?(worker)
      assert Repo.reload!(pending).attempts == 1

      # Con el adapter sano, el siguiente tick reintenta y entrega.
      backdate!(Repo.reload!(pending), 3600)

      send(worker, :tick)
      _ = :sys.get_state(worker)

      assert Repo.reload!(pending).delivered_at
    end
  end
end
