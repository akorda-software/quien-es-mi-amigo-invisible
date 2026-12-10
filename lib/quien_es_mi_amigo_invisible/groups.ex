defmodule QuienEsMiAmigoInvisible.Groups do
  @moduledoc """
  Dominio del juego: grupos, invitaciones/membresías, bloqueos, sorteo,
  chats anónimos y notificaciones (SPEC secciones 3–14).

  ## Reglas del módulo

    * Toda función pública recibe el `QuienEsMiAmigoInvisible.Accounts.Scope`
      como primer argumento; la autorización ocurre **aquí**, no en la UI.
    * Toda mutación relevante corre en una transacción que bloquea la fila
      del grupo con `SELECT ... FOR UPDATE`: las mutaciones de un mismo
      grupo quedan serializadas y no hay estados intermedios visibles.
    * Los getters devuelven **DTOs autorizados por consulta**: cada vista
      carga por query exactamente los datos permitidos para ese usuario
      (nunca se carga el mapa completo de asignaciones/colores para luego
      ocultarlos en plantilla).
    * Los IDs de grupos/conversaciones son UUID (no enumerables) y toda
      vista verifica pertenencia; el acceso ajeno devuelve `{:error, :not_found}`
      sin revelar existencia.
    * Phoenix.PubSub se usa solo como aviso genérico `{:groups, evento, group_id, meta}`
      con IDs, para que cada cliente recargue con sus propios permisos.
      Los eventos se emiten **después** del commit de la transacción.
    * Los emails se encolan como `Groups.Notification` (outbox con
      `dedup_key` único) dentro de la misma transacción; el envío real lo
      hace un worker posterior. El dominio nunca envía email directamente.

  ## Errores

  Las funciones devuelven `{:ok, value}`, `{:error, atomo}`, `{:error, changeset}`
  o `{:error, mapa}` (p.ej. `%{invalid_emails: [...]}`). Ver `docs/DOMAIN_API.md`
  para el contrato completo.
  """

  import Ecto.Query
  import QuienEsMiAmigoInvisible.Groups.Tx, only: [with_group_lock: 2, cast_uuid: 1]

  alias Ecto.Changeset
  alias QuienEsMiAmigoInvisible.Accounts.Scope
  alias QuienEsMiAmigoInvisible.Accounts.User
  alias QuienEsMiAmigoInvisible.Groups.Chat
  alias QuienEsMiAmigoInvisible.Groups.Conversation
  alias QuienEsMiAmigoInvisible.Groups.Draw
  alias QuienEsMiAmigoInvisible.Groups.Events
  alias QuienEsMiAmigoInvisible.Groups.Exclusion
  alias QuienEsMiAmigoInvisible.Groups.Group
  alias QuienEsMiAmigoInvisible.Groups.Inbox
  alias QuienEsMiAmigoInvisible.Groups.Membership
  alias QuienEsMiAmigoInvisible.Groups.Message
  alias QuienEsMiAmigoInvisible.Groups.Notification
  alias QuienEsMiAmigoInvisible.Repo

  @pubsub QuienEsMiAmigoInvisible.PubSub
  @member_limit 50
  @contact_limit 200
  @hint_candidate_limit 50

  ### ------------------------------------------------------------------ ###
  ###  Ciclo de vida del grupo                                            ###
  ### ------------------------------------------------------------------ ###

  @doc """
  Crea un grupo y la membresía aceptada de su creador (SPEC 3).

  `creator_user_id` y `locale` los fija el contexto, nunca los attrs:
  el idioma del grupo (invitaciones y notificaciones por email) es el
  del dominio donde lo crea su organizador.
  Devuelve `{:ok, %{group: group, membership: membership}}`.
  """
  def create_group(%Scope{user: %User{} = user}, attrs, opts \\ []) when is_map(attrs) do
    Repo.transaction(fn ->
      changeset =
        Group.create_changeset(%Group{}, attrs,
          creator_user_id: user.id,
          locale: Keyword.get(opts, :locale)
        )

      with {:ok, group} <- Repo.insert(changeset) do
        {:ok, membership} =
          %Membership{}
          |> Membership.creator_changeset(%{
            group_id: group.id,
            email: Membership.normalize_email(user.email),
            user_id: user.id
          })
          |> Repo.insert()

        {:ok, %{group: group, membership: membership}}
      else
        {:error, changeset} -> Repo.rollback(changeset)
      end
    end)
    |> case do
      {:ok, {:ok, created}} -> {:ok, created}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Changeset de formulario para crear/editar un grupo (sin efectos).
  """
  def change_group(%Group{} = group, attrs \\ %{}) do
    if group.id do
      Group.update_changeset(group, attrs)
    else
      Group.create_changeset(group, attrs)
    end
  end

  @doc """
  Edita el grupo según las reglas por estado (SPEC 3.1/3.2). Solo el creador.

    * `"invitando"`: nombre, presupuesto, fecha/lugar, bienvenida, wishlist.
    * `"sorteado"`: solo fecha/lugar de entrega; si cambian, se inserta un
      mensaje de sistema en las conversaciones activas.
    * `"cancelado"`: nada editable.

  La modalidad es inmutable: jamás se castea en edición.
  """
  def update_group(%Scope{user: %User{} = user}, group_id, attrs) when is_map(attrs) do
    with_group_lock(group_id, fn group ->
      with :ok <- require_creator(group, user),
           :ok <- require_status(group, ["invitando", "sorteado"]) do
        case Repo.update(Group.update_changeset(group, attrs)) do
          {:ok, updated} ->
            # La bandeja solo muestra el nombre del grupo.
            events = [{:group_updated, %{inbox: updated.name != group.name}}]

            events =
              if announce_exchange_change?(group, updated) do
                announce_exchange_change(updated)
                [{:conversation_updated, %{}} | events]
              else
                events
              end

            {:ok, updated, events}

          {:error, changeset} ->
            Repo.rollback(changeset)
        end
      end
    end)
  end

  @doc """
  Transfiere la corona a una membresía aceptada del grupo (SPEC 7.4).

  Requisito previo para que el creador pueda abandonar un grupo sorteado.
  Valido en `"invitando"` y `"sorteado"`.
  """
  def transfer_creator(%Scope{user: %User{} = user}, group_id, to_membership_id) do
    with {:ok, membership_id} <- cast_uuid(to_membership_id) do
      with_group_lock(group_id, fn group ->
        with :ok <- require_creator(group, user),
             :ok <- require_status(group, ["invitando", "sorteado"]) do
          target = Repo.get_by(Membership, id: membership_id, group_id: group.id)

          cond do
            target == nil ->
              Repo.rollback(:not_found)

            target.status != "aceptada" ->
              Repo.rollback(:target_not_accepted)

            target.user_id == group.creator_user_id ->
              Repo.rollback(:already_creator)

            true ->
              {:ok, updated} =
                group
                |> Changeset.change(creator_user_id: target.user_id)
                |> Repo.update()

              {:ok, updated, [{:group_updated, %{inbox: false}}]}
          end
        end
      end)
    end
  end

  @doc """
  Archiva un grupo sorteado (SPEC 3.2): solo lo oculta de la lista
  principal, no borra chats. Idempotente. Solo el creador.
  """
  def archive_group(%Scope{user: %User{} = user}, group_id) do
    with_group_lock(group_id, fn group ->
      with :ok <- require_creator(group, user),
           :ok <-
             if(group.status == "sorteado", do: :ok, else: {:error, :not_drawn}) do
        if group.archived_at do
          {:ok, group}
        else
          {:ok, updated} =
            group |> Changeset.change(archived_at: DateTime.utc_now(:second)) |> Repo.update()

          {:ok, updated, [:group_updated]}
        end
      end
    end)
  end

  @doc """
  Cancela el grupo desde `"invitando"` (SPEC 3.2/14). Solo el creador.

  Las invitaciones pendientes caducan (`"caducada"`) y no cabe sorteo ni
  invitación posterior.
  """
  def cancel_group(%Scope{user: %User{} = user}, group_id) do
    with_group_lock(group_id, fn group ->
      with :ok <- require_creator(group, user),
           :ok <- require_status(group, ["invitando"]) do
        {:ok, updated} =
          group |> Changeset.change(status: "cancelado") |> Repo.update()

        now = DateTime.utc_now(:second)

        from(m in Membership,
          where: m.group_id == ^group.id and m.status == "pendiente"
        )
        |> Repo.update_all(set: [status: "caducada", updated_at: now])

        {:ok, updated, [:group_updated, :memberships_updated]}
      end
    end)
  end

  ### ------------------------------------------------------------------ ###
  ###  Vistas                                                             ###
  ### ------------------------------------------------------------------ ###

  @doc """
  Dashboard (SPEC sección 12): "Mis grupos" + "Invitaciones pendientes".

  Devuelve `{:ok, %{groups: [dto], invitations: [dto]}}`. Los grupos
  archivados se ocultan salvo `include_archived: true`. Las invitaciones
  se resuelven por email de la cuenta (una cuenta sin registrar no tiene
  dashboard; su invitación le llega por email).
  """
  def list_dashboard(%Scope{user: %User{} = user}, opts \\ []) do
    include_archived = Keyword.get(opts, :include_archived, false)

    rows =
      Repo.all(
        from m in Membership,
          join: g in Group,
          on: g.id == m.group_id,
          where: m.user_id == ^user.id and m.status == "aceptada",
          order_by: [desc: g.inserted_at],
          select: {m, g}
      )

    rows =
      if include_archived do
        rows
      else
        Enum.reject(rows, fn {_m, g} -> g.archived_at end)
      end

    group_ids = Enum.map(rows, fn {_m, g} -> g.id end)

    member_counts =
      if group_ids == [] do
        %{}
      else
        Repo.all(
          from m in Membership,
            where: m.group_id in ^group_ids and m.status == "aceptada",
            group_by: m.group_id,
            select: {m.group_id, count(m.id)}
        )
        |> Map.new()
      end

    groups =
      Enum.map(rows, fn {membership, group} ->
        %{
          id: group.id,
          name: group.name,
          mode: group.mode,
          status: group.status,
          archived?: not is_nil(group.archived_at),
          budget_enabled: group.budget_enabled,
          budget_amount: group.budget_amount,
          budget_currency: group.budget_currency,
          date_enabled: group.date_enabled,
          exchange_date: group.exchange_date,
          exchange_place: group.exchange_place,
          wishlist_enabled: group.wishlist_enabled,
          member_count: Map.get(member_counts, group.id, 0),
          role: if(group.creator_user_id == user.id, do: :creator, else: :member),
          my_membership_id: membership.id,
          inserted_at: group.inserted_at
        }
      end)

    invitations =
      Repo.all(
        from m in Membership,
          join: g in Group,
          on: g.id == m.group_id,
          join: u in User,
          on: u.id == g.creator_user_id,
          where:
            m.email == ^Membership.normalize_email(user.email) and
              m.status == "pendiente" and
              g.status == "invitando",
          order_by: [desc: m.inserted_at],
          select: {m, g, u.name}
      )
      |> Enum.map(fn {membership, group, creator_name} ->
        %{
          membership_id: membership.id,
          group_id: group.id,
          group_name: group.name,
          mode: group.mode,
          creator_name: creator_name,
          welcome_message: group.welcome_message,
          budget_enabled: group.budget_enabled,
          budget_amount: group.budget_amount,
          budget_currency: group.budget_currency,
          date_enabled: group.date_enabled,
          exchange_date: group.exchange_date,
          exchange_place: group.exchange_place,
          wishlist_enabled: group.wishlist_enabled,
          invited_at: membership.inserted_at
        }
      end)

    {:ok, %{groups: groups, invitations: invitations}}
  end

  @doc """
  Vista autorizada del grupo para el usuario del scope (lobby o
  post-sorteo, SPEC 4.3 y 12).

  Reconoce como espectador válido al miembro aceptado (por `user_id`) y
  también al **invitado pendiente cuyo email coincide exactamente**
  (normalizado) con el de la cuenta aunque aún no tenga `user_id`: así la
  pantalla de invitación desde el enlace del email funciona con esta
  misma vista + `respond_invitation/3`, sin API extra y sin filtrar a
  terceros (emails distintos reciben `{:error, :not_found}`). Al
  pendiente se le oculta el roster y las conversaciones; su DTO `me`
  lleva `status: "pendiente"` y su `membership_id` para aceptar/rechazar.

  La query carga solo lo permitido: la wishlist y el color secreto que
  viajan son **los propios**; el roster proyecta nombres (aceptados) o
  emails ofuscados (pendientes) sin colores ni wishlists ajenos; el
  creador ve además sus bloqueos y el diagnóstico de sorteo; tras el
  sorteo cada miembro ve sus dos conversaciones solo con la etiqueta
  permitida por modalidad (nombre en clásica, color en ciega, anónimo en
  la vista "quién me regala"). Las conversaciones cerradas por abandono
  se listan con `label: nil` (genérica "cerrada", sin datos del antiguo
  receiver).

  Devuelve `{:ok, %{group: dto, me: dto, roster: [dto], exclusions: [dto] | nil,
  conversations: [dto] | [], draw_readiness: map | nil}}` o
  `{:error, :not_found}` (incluye no-miembros, emails no invitados y
  expulsados/salidos).
  """
  def get_group_view(%Scope{user: %User{} = user}, group_id) do
    with {:ok, group_id} <- cast_uuid(group_id),
         %Group{} = group <- Repo.get(Group, group_id),
         %Membership{status: me_status} = me when me_status in ["aceptada", "pendiente"] <-
           find_membership_for_view(group, user) do
      creator? = group.creator_user_id == user.id
      me_accepted? = me.status == "aceptada"
      drawn? = group.status == "sorteado"

      roster_rows =
        if me_accepted? do
          Repo.all(
            from m in Membership,
              left_join: u in User,
              on: u.id == m.user_id,
              where: m.group_id == ^group.id and m.status in ["aceptada", "pendiente"],
              select: %{
                id: m.id,
                status: m.status,
                name: u.name,
                user_id: m.user_id,
                email: m.email,
                can_invite: m.can_invite,
                joined_at: m.joined_at,
                inserted_at: m.inserted_at
              }
          )
        else
          []
        end

      member_count = accepted_count(group.id)

      roster =
        roster_rows
        |> Enum.sort_by(&{&1.status != "aceptada", &1.joined_at || &1.inserted_at})
        |> Enum.map(fn row ->
          case row.status do
            "aceptada" ->
              %{
                membership_id: row.id,
                status: "aceptada",
                name: row.name,
                is_creator?: row.user_id == group.creator_user_id,
                can_invite?: row.can_invite
              }

            "pendiente" ->
              %{
                membership_id: row.id,
                status: "pendiente",
                email: obfuscate_email(row.email),
                is_creator?: false
              }
          end
        end)

      me_dto = %{
        membership_id: me.id,
        status: me.status,
        role: if(creator?, do: :creator, else: :member),
        display_name: user.name,
        secret_color: if(group.mode == "ciega" and drawn? and me_accepted?, do: me.secret_color),
        wishlist: me.wishlist,
        wishlist_enabled?: group.wishlist_enabled,
        wishlist_editable?: me_accepted? and group.wishlist_enabled and wishlist_editable?(group),
        can_leave?:
          me_accepted? and not creator? and group.status in ["invitando", "sorteado"] and
            is_nil(group.archived_at)
      }

      exclusions =
        if creator? and group.status == "invitando" do
          names =
            Repo.all(
              from m in Membership,
                join: u in User,
                on: u.id == m.user_id,
                where: m.group_id == ^group.id and m.status == "aceptada",
                select: {m.id, u.name}
            )
            |> Map.new()

          Repo.all(from e in Exclusion, where: e.group_id == ^group.id, order_by: e.inserted_at)
          |> Enum.map(fn exclusion ->
            %{
              id: exclusion.id,
              giver_membership_id: exclusion.giver_membership_id,
              receiver_membership_id: exclusion.receiver_membership_id,
              giver_name: names[exclusion.giver_membership_id],
              receiver_name: names[exclusion.receiver_membership_id]
            }
          end)
        end

      conversations =
        if drawn? and me_accepted? do
          conversation_summaries(group, me)
        else
          []
        end

      draw_readiness =
        if creator? and group.status == "invitando" do
          compute_draw_readiness(group)
        end

      {:ok,
       %{
         group: %{
           id: group.id,
           name: group.name,
           mode: group.mode,
           status: group.status,
           archived?: not is_nil(group.archived_at),
           budget_enabled: group.budget_enabled,
           budget_amount: group.budget_amount,
           budget_currency: group.budget_currency,
           date_enabled: group.date_enabled,
           exchange_date: group.exchange_date,
           exchange_place: group.exchange_place,
           welcome_message: group.welcome_message,
           wishlist_enabled: group.wishlist_enabled,
           member_count: member_count,
           created_by_me?: creator?,
           can_invite?: creator? or (me_accepted? and me.can_invite),
           # Enlace de invitación: solo lo ve quien puede invitar.
           invite_token:
             if((creator? or (me_accepted? and me.can_invite)) and group.status == "invitando",
               do: group.invite_token
             ),
           invite_image_key: group.invite_image_key,
           inserted_at: group.inserted_at
         },
         me: me_dto,
         roster: roster,
         exclusions: exclusions,
         conversations: conversations,
         draw_readiness: draw_readiness
       }}
    else
      _ -> {:error, :not_found}
    end
  end

  ### ------------------------------------------------------------------ ###
  ###  Invitaciones y membresías                                          ###
  ### ------------------------------------------------------------------ ###

  @doc """
  Divide un blob pegado (comas, espacios, saltos, punto y coma) en emails
  normalizados únicos (SPEC 4.1).
  """
  def parse_emails(blob) when is_binary(blob) do
    blob
    |> String.split(~r/[,\s;]+/, trim: true)
    |> normalize_emails()
  end

  defp normalize_emails(emails) do
    emails
    |> Enum.map(&Membership.normalize_email/1)
    |> Enum.reject(&(&1 in [nil, ""]))
    |> Enum.uniq()
  end

  @doc """
  Invita un lote de emails (SPEC 4.1). El creador o un miembro aceptado
  con permiso `can_invite` (ver `set_can_invite/4`); solo `"invitando"`.

    * Validación **atómica**: si algún email es inválido, ya es miembro o
      es el email del creador, no se inserta nada.
    * Idempotente: emails ya pendientes se omiten (con `resend: true` se
      re-encola la notificación de invitación, máximo una por día).
    * Reinvita memberships `rechazada`/`salida`/`expulsada` a `"pendiente"`.
    * Todos los invitados reciben email, tengan cuenta o no (a quien ya la
      tiene, la invitación además le aparece en su panel).
    * Guarda quién escribió cada email (`invited_by_user_id`): alimenta
      `list_invite_contacts/2`.
    * Límite de #{@member_limit} miembros activos (aceptados + pendientes).

  Devuelve `{:ok, %{invited: [dto], reinvited: [dto], skipped: [dto]}}`.
  Errores: `{:error, %{invalid_emails: [...] | nil, already_members: [...] | nil}}`,
  `{:error, :self_invite | :member_limit_exceeded | :cannot_invite | :already_drawn | :group_cancelled | :no_emails}`.
  """
  def invite(%Scope{user: %User{} = user}, group_id, emails, opts \\ []) when is_list(emails) do
    normalized = normalize_emails(emails)
    invalid = Enum.reject(normalized, &valid_email?/1)

    cond do
      normalized == [] ->
        {:error, :no_emails}

      invalid != [] ->
        {:error, %{invalid_emails: invalid}}

      true ->
        with_group_lock(group_id, fn group ->
          with :ok <- require_invite_rights(group, user),
               :ok <- require_status(group, ["invitando"]),
               :ok <- reject_own_email(normalized, user) do
            invite_emails(group, user, normalized, opts)
          end
        end)
    end
  end

  defp invite_emails(group, user, emails, opts) do
    existing =
      Repo.all(from m in Membership, where: m.group_id == ^group.id and m.email in ^emails)
      |> Map.new(&{&1.email, &1})

    {to_create, to_reinvite, skipped, already_members} =
      Enum.reduce(emails, {[], [], [], []}, fn email, acc ->
        {create, reinvite, skip, already} = acc

        case existing[email] do
          nil ->
            {[email | create], reinvite, skip, already}

          %Membership{status: "pendiente"} = membership ->
            {create, reinvite, [membership | skip], already}

          %Membership{status: "aceptada"} ->
            {create, reinvite, skip, [email | already]}

          %Membership{} = membership ->
            {create, [membership | reinvite], skip, already}
        end
      end)

    if already_members != [] do
      Repo.rollback(%{already_members: Enum.reverse(already_members)})
    end

    active_count =
      Repo.one(
        from m in Membership,
          where: m.group_id == ^group.id and m.status in ["aceptada", "pendiente"],
          select: count(m.id)
      )

    # Las reinvitadas vuelven a estado activo ("pendiente"): cuentan para
    # el límite igual que las nuevas, o el tope de miembros activos se
    # saltaría reinvitando terminales.
    if active_count + length(to_create) + length(to_reinvite) > @member_limit do
      Repo.rollback(:member_limit_exceeded)
    end

    # Todos reciben el email, tengan cuenta o no: a quien ya la tiene la
    # invitación también le aparece en su panel, pero el correo es lo que
    # le avisa.
    created =
      Enum.reverse(to_create)
      |> Enum.map(fn email ->
        {:ok, membership} =
          %Membership{}
          |> Membership.invitation_changeset(email)
          |> Changeset.change(group_id: group.id, invited_by_user_id: user.id)
          |> Repo.insert()

        enqueue_invitation(group, user, membership, "invitation:#{membership.id}")
        membership
      end)

    reinvited =
      Enum.reverse(to_reinvite)
      |> Enum.map(fn membership ->
        {:ok, membership} =
          membership
          |> Membership.reinvite_changeset()
          |> Changeset.change(invited_by_user_id: user.id)
          |> Repo.update()

        dedup_key = "invitation:#{membership.id}:#{next_invitation_sequence(membership.id)}"
        enqueue_invitation(group, user, membership, dedup_key)
        membership
      end)

    resent =
      if opts[:resend] do
        Enum.map(skipped, fn membership ->
          # Como mucho un reenvío por día (dedup_key con la fecha).
          dedup_key = "invitation:#{membership.id}:#{Date.utc_today()}"
          enqueue_invitation(group, user, membership, dedup_key)
          membership
        end)
      else
        []
      end

    {:ok,
     %{
       invited: Enum.map(created, &invitation_dto/1),
       reinvited: Enum.map(reinvited, &invitation_dto/1),
       skipped: Enum.map(Enum.uniq(skipped ++ resent), &invitation_dto/1)
     }, [:memberships_updated]}
  end

  @doc """
  Sugerencias para invitar a un grupo: los emails que **tú mismo** has
  invitado antes en cualquier grupo (la familia o el trabajo de cada año),
  del más reciente al más antiguo, sin los que ya están en este grupo
  (pendientes o aceptados) ni el tuyo.

  Nunca incluye emails que haya escrito otra persona: la app no enseña los
  emails de los demás miembros y las sugerencias no pueden filtrarlos.
  Solo para quien puede invitar en ese grupo (y mientras se invita); si
  no, `[]`. Devuelve una lista de emails (como mucho `#{@contact_limit}`).
  """
  def list_invite_contacts(%Scope{user: %User{} = user}, group_id) do
    with {:ok, group_id} <- cast_uuid(group_id),
         %Group{status: "invitando"} = group <- Repo.get(Group, group_id),
         :ok <- require_invite_rights(group, user) do
      in_group =
        from m in Membership,
          where: m.group_id == ^group_id and m.status in ["aceptada", "pendiente"],
          select: m.email

      Repo.all(
        from m in Membership,
          where: m.invited_by_user_id == ^user.id,
          where: m.email != ^Membership.normalize_email(user.email),
          where: m.email not in subquery(in_group),
          group_by: m.email,
          order_by: [desc: max(m.inserted_at)],
          limit: @contact_limit,
          select: m.email
      )
    else
      _ -> []
    end
  end

  ### Enlace de invitación ###

  @doc """
  Token del enlace de invitación del grupo (`/join/<token>`), creándolo si
  aún no tiene. Para quien puede invitar (creador o miembro con permiso) y
  solo mientras se invita. `{:ok, token}` o `{:error, reason}`.
  """
  def invite_link(%Scope{user: %User{} = user}, group_id) do
    with_group_lock(group_id, fn group ->
      with :ok <- require_invite_rights(group, user),
           :ok <- require_status(group, ["invitando"]) do
        case group.invite_token do
          nil -> put_invite_token(group)
          token -> {:ok, token}
        end
      end
    end)
  end

  @doc """
  Cambia el enlace de invitación: el anterior deja de valer (por si se ha
  compartido donde no debía). Solo quien creó el grupo. `{:ok, token}`.
  """
  def reset_invite_link(%Scope{user: %User{} = user}, group_id) do
    with_group_lock(group_id, fn group ->
      with :ok <- require_creator(group, user),
           :ok <- require_status(group, ["invitando"]) do
        put_invite_token(group)
      end
    end)
  end

  defp put_invite_token(group) do
    token = :crypto.strong_rand_bytes(16) |> Base.url_encode64(padding: false)

    case Repo.update(Changeset.change(group, invite_token: token)) do
      {:ok, _group} -> {:ok, token, [{:group_updated, %{inbox: false}}]}
      {:error, changeset} -> Repo.rollback(changeset)
    end
  end

  @max_invite_image_bytes 400_000

  @doc """
  Guarda la imagen de vista previa del enlace de invitación: PNG de
  1200×630 que dibuja el navegador de quien invita (el servidor no tiene
  con qué dibujar texto). `key` resume lo que muestra (nombre, fecha…) para
  saber cuándo hay que rehacerla. Para quien puede invitar, mientras se
  invita. `{:ok, key}` o `{:error, :invalid_image | reason}`.
  """
  def put_invite_image(%Scope{user: %User{} = user}, group_id, png, key)
      when is_binary(png) and is_binary(key) do
    with :ok <- validate_invite_image(png, key) do
      with_group_lock(group_id, fn group ->
        with :ok <- require_invite_rights(group, user),
             :ok <- require_status(group, ["invitando"]) do
          {1, _} =
            Repo.update_all(from(g in Group, where: g.id == ^group.id),
              set: [invite_image: png, invite_image_key: key]
            )

          {:ok, key}
        end
      end)
    end
  end

  def put_invite_image(_scope, _group_id, _png, _key), do: {:error, :invalid_image}

  # PNG de verdad (firma y cabecera IHDR), 1200×630 y de tamaño razonable.
  defp validate_invite_image(
         <<137, 80, 78, 71, 13, 10, 26, 10, _len::32, "IHDR", 1200::32, 630::32, _rest::binary>> =
           png,
         key
       )
       when byte_size(png) <= @max_invite_image_bytes and byte_size(key) in 1..64,
       do: :ok

  defp validate_invite_image(_png, _key), do: {:error, :invalid_image}

  @doc """
  Imagen de vista previa de un enlace de invitación: `{:ok, png, key}` o
  `:error` (enlace inexistente o sin imagen todavía).
  """
  def invite_image(token) when is_binary(token) and token != "" do
    query =
      from g in Group,
        where: g.invite_token == ^token and not is_nil(g.invite_image),
        select: {g.invite_image, g.invite_image_key}

    case Repo.one(query) do
      {png, key} -> {:ok, png, key}
      nil -> :error
    end
  end

  def invite_image(_token), do: :error

  @doc """
  Vista previa pública de un enlace de invitación (sin sesión): lo que
  enseña el billete de `/join/<token>`. Quien tiene el enlace ya puede
  ver el nombre del grupo y quién lo organiza; nada de miembros ni emails.

  `{:ok, preview}` con `%{group_id, group_name, mode, creator_name,
  welcome_message, budget_*, date_enabled, exchange_date, exchange_place,
  wishlist_enabled, open?}` (`open?`: aún se puede entrar) o
  `{:error, :not_found}` (enlace inexistente o cambiado).
  """
  def get_invite_preview(token) when is_binary(token) and token != "" do
    query =
      from g in Group,
        join: u in User,
        on: u.id == g.creator_user_id,
        where: g.invite_token == ^token,
        select: {g, u.name}

    case Repo.one(query) do
      {group, creator_name} ->
        {:ok,
         %{
           group_id: group.id,
           group_name: group.name,
           mode: group.mode,
           creator_name: creator_name,
           welcome_message: group.welcome_message,
           budget_enabled: group.budget_enabled,
           budget_amount: group.budget_amount,
           budget_currency: group.budget_currency,
           date_enabled: group.date_enabled,
           exchange_date: group.exchange_date,
           exchange_place: group.exchange_place,
           wishlist_enabled: group.wishlist_enabled,
           invite_image_key: group.invite_image_key,
           open?: group.status == "invitando" and is_nil(group.archived_at)
         }}

      nil ->
        {:error, :not_found}
    end
  end

  def get_invite_preview(_token), do: {:error, :not_found}

  @doc """
  Entra en un grupo con su enlace de invitación, con la cuenta de la
  sesión (su email y su nombre). Solo mientras se invita.

    * Ya dentro: `{:ok, %{group_id, joined?: false}}` (no hace nada).
    * Con una invitación pendiente a su email: la acepta.
    * Salido o que rechazó antes: vuelve a entrar.
    * Expulsado: `{:error, :expelled}` (quien organiza le sacó; puede
      volver a invitarle por email).
    * Respeta el límite de #{@member_limit} miembros activos.

  `{:ok, %{group_id, joined?: true}}` o `{:error, :not_found |
  :already_drawn | :group_cancelled | :expelled | :member_limit_exceeded}`.
  """
  def join_by_link(%Scope{user: %User{} = user}, token) when is_binary(token) and token != "" do
    case Repo.one(from g in Group, where: g.invite_token == ^token, select: g.id) do
      nil ->
        {:error, :not_found}

      group_id ->
        with_group_lock(group_id, fn group ->
          cond do
            # El enlace pudo cambiar mientras esperábamos el lock.
            group.invite_token != token -> Repo.rollback(:not_found)
            group.status == "sorteado" -> Repo.rollback(:already_drawn)
            group.status != "invitando" -> Repo.rollback(:group_cancelled)
            true -> join_group(group, user)
          end
        end)
    end
  end

  def join_by_link(_scope, _token), do: {:error, :not_found}

  defp join_group(group, user) do
    email = Membership.normalize_email(user.email)
    linked = Repo.get_by(Membership, group_id: group.id, user_id: user.id)
    by_email = Repo.get_by(Membership, group_id: group.id, email: email)
    joined = {:ok, %{group_id: group.id, joined?: true}, [:memberships_updated]}

    case {linked, by_email} do
      {%Membership{status: "aceptada"}, _} ->
        {:ok, %{group_id: group.id, joined?: false}}

      {%Membership{status: "expulsada"}, _} ->
        Repo.rollback(:expelled)

      {nil, %Membership{status: "expulsada"}} ->
        Repo.rollback(:expelled)

      # Invitación pendiente (vinculada o a su email): aceptarla.
      {%Membership{status: "pendiente"} = pending, _} ->
        {:ok, _} = Repo.update(Membership.accept_changeset(pending, user))
        joined

      {nil, %Membership{status: "pendiente"} = pending} ->
        {:ok, _} = Repo.update(Membership.accept_changeset(pending, user))
        joined

      # Ese email ya está dentro con otra cuenta: no se duplica.
      {nil, %Membership{status: "aceptada"}} ->
        {:ok, %{group_id: group.id, joined?: false}}

      # Salió o rechazó antes: vuelve (fresco, como una reinvitación).
      {%Membership{} = previous, _} ->
        require_room!(group)
        rejoin!(previous, user)
        joined

      {nil, %Membership{} = previous} ->
        require_room!(group)
        rejoin!(previous, user)
        joined

      {nil, nil} ->
        require_room!(group)

        {:ok, _} =
          %Membership{group_id: group.id}
          |> Membership.creator_changeset(%{
            email: email,
            user_id: user.id
          })
          |> Repo.insert()

        joined
    end
  end

  defp rejoin!(previous, user) do
    {:ok, _} =
      previous
      |> Membership.reinvite_changeset()
      |> Repo.update!()
      |> Membership.accept_changeset(user)
      |> Repo.update()
  end

  defp require_room!(group) do
    active =
      Repo.one(
        from m in Membership,
          where: m.group_id == ^group.id and m.status in ["aceptada", "pendiente"],
          select: count(m.id)
      )

    if active + 1 > @member_limit, do: Repo.rollback(:member_limit_exceeded)
  end

  defp enqueue_invitation(group, user, membership, dedup_key) do
    enqueue_notification(%{
      group_id: group.id,
      membership_id: membership.id,
      kind: "invitation",
      dedup_key: dedup_key,
      payload: %{group_name: group.name, inviter_name: user.name, mode: group.mode}
    })
  end

  defp invitation_dto(%Membership{} = membership) do
    %{membership_id: membership.id, email: membership.email, status: membership.status}
  end

  defp next_invitation_sequence(membership_id) do
    Repo.one(
      from n in Notification,
        where: n.membership_id == ^membership_id and n.kind == "invitation",
        select: count(n.id)
    ) + 1
  end

  @doc """
  Otorga o retira a un miembro aceptado el permiso de invitar (el
  creador delega invitaciones, nada más: expulsar, sortear, bloqueos
  y resto de poderes siguen siendo solo suyos).

  Solo el creador, solo en `"invitando"`, solo a membresías
  `"aceptada"` que no sean la suya. Devuelve `{:ok, dto, eventos}` o
  `{:error, :only_creator | :invalid_status | :already_creator |
  :grant_not_accepted | :not_found}`.
  """
  def set_can_invite(%Scope{user: %User{} = user}, group_id, membership_id, can_invite)
      when is_boolean(can_invite) do
    with {:ok, group_id} <- cast_uuid(group_id),
         {:ok, membership_id} <- cast_uuid(membership_id),
         %Membership{group_id: ^group_id} <- Repo.get(Membership, membership_id) do
      with_group_lock(group_id, fn group ->
        # Recarga dentro del lock (ver respond_invitation): el struct
        # previo puede estar rancio tras esperar el lock.
        membership = Repo.get!(Membership, membership_id)

        with :ok <- require_creator(group, user),
             :ok <- require_status(group, ["invitando"]) do
          cond do
            membership.user_id == group.creator_user_id ->
              {:error, :already_creator}

            membership.status != "aceptada" ->
              {:error, :grant_not_accepted}

            true ->
              case Repo.update(Membership.invite_rights_changeset(membership, can_invite)) do
                {:ok, updated} ->
                  {:ok, invitation_dto(updated), [:memberships_updated]}

                {:error, changeset} ->
                  Repo.rollback(changeset)
              end
          end
        end
      end)
    else
      _ -> {:error, :not_found}
    end
  end

  @doc """
  Acepta (`:accept`) o rechaza (`:reject`) una invitación (SPEC 4.2).

  Vinculación estricta: la cuenta solo puede responder si su email coincide
  exactamente (normalizado) con el email invitado. Al aceptar se fija
  `user_id`, nombre visible y `joined_at`. Rechazar es definitivo para esa
  invitación (el creador puede reinvitar).

  La membresía se **recarga por id dentro del lock del grupo**: el struct
  leído antes de esperar el lock puede estar rancio si una mutación
  concurrente (expulsión, salida, cancelación) hizo commit mientras
  esperábamos; usar el rancio resucitaría memberships terminadas.

  Identidad por `user_id`: si la cuenta ya tiene otra membresía activa en
  el grupo (típico tras cambiar el email confirmado y recibir una
  invitación nueva), aceptar devuelve `{:error, :already_member}` sin
  duplicar. Si la anterior es terminal (`rechazada`/`expulsada`/`salido`)
  se reconcilia —solo posible pre-sorteo, porque responder invitaciones
  exige grupo `"invitando"` (sin chats)— desvinculando el `user_id` de la
  vieja y vinculando la nueva: nunca hay dos filas con `user_id`.
  """
  def respond_invitation(%Scope{user: %User{} = user}, membership_id, decision)
      when decision in [:accept, :reject] do
    with {:ok, membership_id} <- cast_uuid(membership_id),
         %Membership{group_id: group_id} <- Repo.get(Membership, membership_id) do
      with_group_lock(group_id, fn group ->
        # Recarga por id DENTRO del lock: el struct leído antes de esperar
        # el lock puede estar rancio si una mutación concurrente (expulsión,
        # salida, cancelación) hizo commit mientras esperábamos; usarlo
        # resucitaría membresías terminadas (ver groups_concurrency_test).
        membership = Repo.get!(Membership, membership_id)
        invited_email = Membership.normalize_email(user.email)

        with :ok <-
               if(membership.email == invited_email,
                 do: :ok,
                 else: {:error, :email_mismatch}
               ),
             :ok <- require_status(group, ["invitando"]),
             :ok <-
               if(membership.status == "pendiente",
                 do: :ok,
                 else: {:error, :invalid_status}
               ) do
          case decision do
            :accept -> accept_invitation(group, membership, user)
            :reject -> reject_invitation(group, membership, user)
          end
        end
      end)
    else
      _ -> {:error, :not_found}
    end
  end

  # Aceptación con identidad `user_id` bajo lock: a lo sumo una membresía
  # vinculada por (grupo, cuenta), garantía doble (check aquí + índice
  # único parcial en BD).
  defp accept_invitation(%Group{} = group, %Membership{} = membership, %User{} = user) do
    case Repo.get_by(Membership, group_id: group.id, user_id: user.id) do
      %Membership{id: id, status: status}
      when id != membership.id and status in ["aceptada", "pendiente"] ->
        Repo.rollback(:already_member)

      %Membership{} = previous when previous.id != membership.id ->
        # Membresía terminal de esta misma cuenta (p.ej. expulsada tras
        # cambiar el email confirmado): reconciliar desvinculando la vieja.
        # Solo llega aquí en grupo "invitando" (sin chats): responder
        # invitaciones exige ese estado, así que el scope es siempre
        # pre-sorteo. La vieja conserva estado y email histórico.
        {:ok, _unlinked} = Repo.update(Membership.unlink_user_changeset(previous))

        apply_invitation_decision(Membership.accept_changeset(membership, user))

      _other ->
        apply_invitation_decision(Membership.accept_changeset(membership, user))
    end
  end

  # Rechazar no vincula la cuenta si otra membresía del mismo usuario ya
  # ocupa el hueco del índice único (group_id, user_id).
  defp reject_invitation(%Group{} = group, %Membership{} = membership, %User{} = user) do
    link_user? =
      case Repo.get_by(Membership, group_id: group.id, user_id: user.id) do
        %Membership{id: id} when id != membership.id -> false
        _other -> true
      end

    apply_invitation_decision(
      Membership.reject_changeset(membership, user, link_user?: link_user?)
    )
  end

  defp apply_invitation_decision(changeset) do
    case Repo.update(changeset) do
      {:ok, updated} ->
        {:ok, invitation_dto(updated), [:memberships_updated]}

      {:error, changeset} ->
        Repo.rollback(changeset)
    end
  end

  @doc """
  El creador expulsa una membresía (SPEC 4.4 y 7.2).

    * En `"invitando"`: vale para pendientes y aceptados; borra los
      bloqueos asociados. El estado pasa a `"expulsada"`. Quitar un
      **pendiente** también lo puede hacer un miembro con permiso de
      invitar (`set_can_invite/4`): quien invita puede desinvitar.
    * En `"sorteado"`: dispara la reparación de cadena (sección 7). Si
      quedarían 2 miembros, exige `confirm_two_left: true`.

  El creador no puede expulsarse a sí mismo (`:cannot_remove_creator`).
  """
  def remove_member(%Scope{user: %User{} = user}, group_id, membership_id, opts \\ []) do
    with {:ok, membership_id} <- cast_uuid(membership_id) do
      with_group_lock(group_id, fn group ->
        target = Repo.get_by(Membership, id: membership_id, group_id: group.id)

        auth =
          if group.status == "invitando" and match?(%Membership{status: "pendiente"}, target) do
            require_invite_rights(group, user)
          else
            require_creator(group, user)
          end

        with :ok <- auth do
          cond do
            target == nil ->
              Repo.rollback(:not_found)

            target.user_id == group.creator_user_id ->
              Repo.rollback(:cannot_remove_creator)

            true ->
              case group.status do
                "invitando" ->
                  if target.status in ["pendiente", "aceptada"] do
                    {:ok, updated} =
                      Repo.update(Membership.status_changeset(target, "expulsada"))

                    delete_exclusions_of(target.id)

                    {:ok, invitation_dto(updated),
                     [:memberships_updated, {:access_revoked, %{membership_id: target.id}}]}
                  else
                    Repo.rollback(:invalid_status)
                  end

                "sorteado" ->
                  if target.status == "aceptada" do
                    repair_after_leave(group, target, "expulsada", opts)
                  else
                    Repo.rollback(:invalid_status)
                  end

                _ ->
                  Repo.rollback(:group_cancelled)
              end
          end
        end
      end)
    end
  end

  @doc """
  El propio participante abandona el grupo (SPEC 4.4 y 7).

    * Pre-sorteo: libre (estado `"salido"`, se borran sus bloqueos).
    * Post-sorteo: reparación de cadena inmediata; con 3→2 exige
      `confirm_two_left: true`; un ciclo recíproco lo bloquea con
      `{:error, :reciprocal_cycle}`.
    * El creador nunca puede salir: `{:error, :creator_must_transfer}`
      (transfiere la corona o cancela). Abandonar dos veces o en grupo
      archivado/cancelado devuelve error sin cambios.
  """
  def leave_group(%Scope{user: %User{} = user}, group_id, opts \\ []) do
    with_group_lock(group_id, fn group ->
      me = Repo.get_by(Membership, group_id: group.id, user_id: user.id)

      cond do
        me == nil ->
          Repo.rollback(:not_found)

        me.status != "aceptada" ->
          Repo.rollback(:invalid_status)

        group.creator_user_id == user.id ->
          Repo.rollback(:creator_must_transfer)

        true ->
          case group.status do
            "invitando" ->
              {:ok, updated} = Repo.update(Membership.status_changeset(me, "salido"))
              delete_exclusions_of(me.id)

              {:ok, invitation_dto(updated),
               [:memberships_updated, {:access_revoked, %{membership_id: me.id}}]}

            "sorteado" ->
              if group.archived_at do
                Repo.rollback(:group_archived)
              else
                repair_after_leave(group, me, "salido", opts)
              end

            _ ->
              Repo.rollback(:group_cancelled)
          end
      end
    end)
  end

  ### ------------------------------------------------------------------ ###
  ###  Bloqueos (exclusiones)                                             ###
  ### ------------------------------------------------------------------ ###

  @doc """
  Crea un bloqueo direccional `giver → receiver` (SPEC sección 5).

  Solo el creador, solo `"invitando"`, solo entre membresías aceptadas
  del mismo grupo. `A → A` se rechaza y los duplicados son idempotentes
  (devuelven el bloqueo existente).
  """
  def add_exclusion(%Scope{user: %User{} = user}, group_id, attrs) do
    giver_id = attrs[:giver_membership_id] || attrs["giver_membership_id"]
    receiver_id = attrs[:receiver_membership_id] || attrs["receiver_membership_id"]

    with {:ok, giver_id} <- cast_uuid(giver_id),
         {:ok, receiver_id} <- cast_uuid(receiver_id) do
      with_group_lock(group_id, fn group ->
        with :ok <- require_creator(group, user),
             :ok <- require_status(group, ["invitando"]) do
          giver = Repo.get_by(Membership, id: giver_id, group_id: group.id)
          receiver = Repo.get_by(Membership, id: receiver_id, group_id: group.id)

          cond do
            giver == nil or receiver == nil ->
              Repo.rollback(:not_found)

            giver.status != "aceptada" or receiver.status != "aceptada" ->
              Repo.rollback(:members_not_accepted)

            giver_id == receiver_id ->
              Repo.rollback(:self_exclusion)

            true ->
              case Repo.get_by(Exclusion,
                     group_id: group.id,
                     giver_membership_id: giver_id,
                     receiver_membership_id: receiver_id
                   ) do
                %Exclusion{} = existing ->
                  {:ok, exclusion_dto(existing)}

                nil ->
                  case %Exclusion{}
                       |> Exclusion.changeset(%{
                         group_id: group.id,
                         giver_membership_id: giver_id,
                         receiver_membership_id: receiver_id
                       })
                       |> Repo.insert() do
                    {:ok, exclusion} ->
                      {:ok, exclusion_dto(exclusion), [:memberships_updated]}

                    {:error, changeset} ->
                      Repo.rollback(changeset)
                  end
              end
          end
        end
      end)
    end
  end

  @doc """
  Borra un bloqueo (SPEC 5.1). Solo el creador, solo `"invitando"`.
  """
  def delete_exclusion(%Scope{user: %User{} = user}, group_id, exclusion_id) do
    with {:ok, exclusion_id} <- cast_uuid(exclusion_id) do
      with_group_lock(group_id, fn group ->
        with :ok <- require_creator(group, user),
             :ok <- require_status(group, ["invitando"]) do
          case Repo.get_by(Exclusion, id: exclusion_id, group_id: group.id) do
            nil ->
              Repo.rollback(:not_found)

            exclusion ->
              case Repo.delete(exclusion) do
                {:ok, deleted} -> {:ok, exclusion_dto(deleted), [:memberships_updated]}
                {:error, changeset} -> Repo.rollback(changeset)
              end
          end
        end
      end)
    end
  end

  ### ------------------------------------------------------------------ ###
  ###  Sorteo                                                             ###
  ### ------------------------------------------------------------------ ###

  @doc """
  Diagnóstico del botón de sortear (SPEC 6.1/6.3), solo para el creador.

  Devuelve `{:ok, %{can_draw: boolean, reason: atom | nil, accepted_count,
  pending_count, hint_exclusion_ids: [uuid]}}`. `hint_exclusion_ids` son
  los bloqueos cuya eliminación individual haría el sorteo factible
  (pista accionable sin revelar solución). Motivos: `:already_drawn`,
  `:group_cancelled`, `:min_members`, `:pending_invites`, `:draw_infeasible`.
  """
  def draw_readiness(%Scope{user: %User{} = user}, group_id) do
    with {:ok, group_id} <- cast_uuid(group_id),
         %Group{} = group <- Repo.get(Group, group_id),
         %Membership{} <- Repo.get_by(Membership, group_id: group.id, user_id: user.id),
         :ok <- require_creator(group, user) do
      {:ok, compute_draw_readiness(group)}
    else
      _ -> {:error, :not_found}
    end
  end

  @doc """
  Ejecuta el sorteo (SPEC sección 6). Solo el creador, solo `"invitando"`.

  Precondiciones (todas): ≥ 3 aceptados, cero pendientes, sorteo factible
  con los bloqueos. Efectos atómicos en una transacción con el grupo
  bloqueado: asignaciones (conversaciones por par) + colores secretos en
  modo ciega + mensaje de sistema inicial + notificaciones `drawn` +
  estado `"sorteado"`.

  Idempotencia ante doble clic: un segundo intento devuelve
  `{:error, :already_drawn}` sin crear nada. Imposibilidad:
  `{:error, :draw_infeasible}` sin sorteo parcial.
  """
  def draw_group(%Scope{user: %User{} = user}, group_id) do
    with_group_lock(group_id, fn group ->
      with :ok <- require_creator(group, user) do
        case group.status do
          "invitando" -> :ok
          "sorteado" -> Repo.rollback(:already_drawn)
          _ -> Repo.rollback(:group_cancelled)
        end

        accepted = accepted_memberships(group.id)
        pending = pending_count(group.id)

        cond do
          length(accepted) < 3 ->
            Repo.rollback(:min_members)

          pending > 0 ->
            Repo.rollback(:pending_invites)

          true ->
            :ok
        end

        exclusions = exclusion_pairs(group.id)
        member_ids = Enum.map(accepted, & &1.id)

        case Draw.draw(member_ids, exclusions) do
          {:error, :impossible} ->
            Repo.rollback(:draw_infeasible)

          {:ok, assignments} ->
            colors =
              if group.mode == "ciega" do
                Draw.colors(member_ids, group.locale)
              else
                %{}
              end

            Enum.each(accepted, fn membership ->
              color = colors[membership.id]

              if color do
                Repo.update!(Membership.secret_color_changeset(membership, color))
              end
            end)

            # Los chats empiezan vacíos: tenerlo abierto ya dice que puedes
            # escribir (sin mensaje de sistema "¡Sorteo hecho!").
            Enum.each(assignments, fn {giver_id, receiver_id} ->
              {:ok, _conversation} =
                %Conversation{}
                |> Conversation.changeset(%{
                  group_id: group.id,
                  giver_membership_id: giver_id,
                  receiver_membership_id: receiver_id
                })
                |> Repo.insert()
            end)

            {:ok, updated} =
              group
              |> Changeset.change(status: "sorteado", drawn_at: DateTime.utc_now(:second))
              |> Repo.update()

            Enum.each(accepted, fn membership ->
              enqueue_notification(%{
                group_id: group.id,
                membership_id: membership.id,
                kind: "drawn",
                dedup_key: "drawn:#{group.id}:#{membership.id}",
                payload: %{group_name: group.name, mode: group.mode}
              })
            end)

            {:ok, updated, [{:drawn, %{}}]}
        end
      end
    end)
  end

  ### ------------------------------------------------------------------ ###
  ###  Wishlist                                                           ###
  ### ------------------------------------------------------------------ ###

  @doc """
  Edita la wishlist propia (SPEC 10). Requiere membresía aceptada, wishlist
  activada por el creador, grupo vivo (`"invitando"` o `"sorteado"` sin
  archivar) y estar a tiempo: editable hasta la fecha de entrega **solo si
  la fecha está activada** (una fecha huérfana con `date_enabled: false`
  no bloquea); sin fecha activada nunca vence. Solo el giver
  correspondiente podrá leerla.

  Errores: `:not_member`, `:wishlist_disabled`, `:group_cancelled`,
  `:group_archived`, `:wishlist_locked` o changeset.
  """
  def update_wishlist(%Scope{user: %User{} = user}, group_id, attrs) when is_map(attrs) do
    with_group_lock(group_id, fn group ->
      me = Repo.get_by(Membership, group_id: group.id, user_id: user.id)

      cond do
        me == nil or me.status != "aceptada" ->
          Repo.rollback(:not_member)

        not group.wishlist_enabled ->
          Repo.rollback(:wishlist_disabled)

        group.status == "cancelado" ->
          Repo.rollback(:group_cancelled)

        group.archived_at != nil ->
          Repo.rollback(:group_archived)

        date_passed?(group) ->
          Repo.rollback(:wishlist_locked)

        true ->
          case Repo.update(Membership.wishlist_changeset(me, attrs)) do
            {:ok, updated} ->
              {:ok, %{wishlist: updated.wishlist}, [:membership_updated]}

            {:error, changeset} ->
              Repo.rollback(changeset)
          end
      end
    end)
  end

  ### ------------------------------------------------------------------ ###
  ###  Chats y bandeja (Groups.Chat, Groups.Inbox)                        ###
  ### ------------------------------------------------------------------ ###

  defdelegate get_conversation(scope, conversation_id), to: Chat
  defdelegate list_messages(scope, conversation_id, opts \\ []), to: Chat
  defdelegate get_message(scope, conversation_id, message_id), to: Chat
  defdelegate send_message(scope, conversation_id, attrs), to: Chat

  defdelegate list_inbox(scope, opts \\ []), to: Inbox
  defdelegate count_unread_messages(scope), to: Inbox
  defdelegate mark_conversation_read(scope, conversation_id), to: Inbox
  defdelegate claim_push_notification(scope, conversation_id), to: Inbox
  defdelegate subscribe_inbox(scope), to: Inbox

  @doc false
  defdelegate inbox_topic(user_id), to: Events

  ### ------------------------------------------------------------------ ###
  ###  PubSub                                                             ###
  ### ------------------------------------------------------------------ ###

  @doc """
  Avisa a todos los grupos de `user` de que ha cambiado su nombre visible.

  El nombre no se copia en la membresía: se lee siempre de la cuenta, así
  que basta con que cada pantalla abierta (lobby, chat, bandeja de quien
  le regala) recargue. Se llama tras guardar el perfil.
  """
  def broadcast_member_renamed(%User{id: user_id}) do
    Repo.all(
      from m in Membership,
        where: m.user_id == ^user_id,
        distinct: true,
        select: m.group_id
    )
    |> Enum.each(&Events.emit({:ok, nil, [:member_renamed]}, &1))
  end

  @doc """
  Suscribe el proceso actual al topic del grupo.

  Autoriza igual que `get_group_view/2`: membresía aceptada vinculada
  por `user_id`, o invitación pendiente cuyo email coincide exactamente
  con el de la cuenta (para que la pantalla de invitación en vivo
  funcione). Salidos/expulsados/rechazados y terceros reciben
  `{:error, :not_found}`.

  Los eventos tienen la forma `{:groups, evento, group_id, meta}` donde
  `meta` solo contiene IDs. Eventos: `:group_updated`, `:memberships_updated`,
  `:membership_updated`, `:member_renamed`, `:drawn`, `:access_revoked`,
  `:conversation_updated`, `:message_created`. Ante cualquier evento, el cliente debe **recargar**
  con sus permisos (la pertenencia se re-verifica en cada query); así un
  miembro expulsado con socket abierto pierde el acceso en el siguiente
  evento.
  """
  def subscribe(%Scope{user: %User{} = user}, group_id) do
    with {:ok, group_id} <- cast_uuid(group_id),
         true <-
           Repo.exists?(
             from m in Membership,
               where:
                 (m.group_id == ^group_id and m.user_id == ^user.id and
                    m.status in ["pendiente", "aceptada"]) or
                   (m.group_id == ^group_id and m.status == "pendiente" and
                      m.email == ^Membership.normalize_email(user.email))
           ) do
      Phoenix.PubSub.subscribe(@pubsub, topic(group_id))
      :ok
    else
      _ -> {:error, :not_found}
    end
  end

  @doc false
  defdelegate topic(group_id), to: Events

  ### ------------------------------------------------------------------ ###
  ###  Notificaciones (outbox)                                            ###
  ### ------------------------------------------------------------------ ###

  @doc """
  Encola notificaciones de recordatorio de entrega (SPEC 10/11): una por
  miembro aceptado a 3 días vista (`"three_days"`) y otro el día de la
  entrega (`"same_day"`). Idempotente por `dedup_key`
  `"reminder:group:membership:fase:fecha"`; cambiar la fecha permite un
  nuevo aviso. No envía email: encola filas para el worker.

  Un worker posterior las leerá con `list_pending_notifications/1`.
  """
  def enqueue_exchange_reminders(today \\ Date.utc_today()) do
    three_days_ahead = Date.add(today, 3)

    groups =
      Repo.all(
        from g in Group,
          where:
            g.status == "sorteado" and g.date_enabled and
              g.exchange_date in ^[today, three_days_ahead] and
              is_nil(g.archived_at)
      )

    total =
      Enum.reduce(groups, 0, fn group, acc ->
        acc + enqueue_reminders_for_group(group, today)
      end)

    {:ok, total}
  end

  defp enqueue_reminders_for_group(group, today) do
    with_group_lock(group.id, fn locked_group ->
      phase = if locked_group.exchange_date == today, do: "same_day", else: "three_days"

      accepted = accepted_memberships(locked_group.id)

      keys =
        Map.new(accepted, fn membership ->
          {"reminder:#{locked_group.id}:#{membership.id}:#{phase}:#{locked_group.exchange_date}",
           membership.id}
        end)

      existing =
        Repo.all(
          from n in Notification, where: n.dedup_key in ^Map.keys(keys), select: n.dedup_key
        )
        |> MapSet.new()

      new_keys = Map.keys(keys) -- MapSet.to_list(existing)

      Enum.each(new_keys, fn key ->
        enqueue_notification(%{
          group_id: locked_group.id,
          membership_id: keys[key],
          kind: "reminder",
          dedup_key: key,
          payload: %{
            group_name: locked_group.name,
            exchange_date: Date.to_iso8601(locked_group.exchange_date),
            exchange_place: locked_group.exchange_place,
            phase: phase
          }
        })
      end)

      if new_keys != [] and locked_group.reminder_sent_on != today do
        locked_group
        |> Changeset.change(reminder_sent_on: today)
        |> Repo.update!()
      end

      {:ok, length(new_keys)}
    end)
    |> case do
      {:ok, count} -> count
      _ -> 0
    end
  end

  ### ------------------------------------------------------------------ ###
  ###  Reparación de cadena (SPEC 7)                                      ###
  ### ------------------------------------------------------------------ ###

  defp repair_after_leave(group, target, new_status, opts) do
    conversations =
      Repo.all(
        from c in Conversation,
          where: c.group_id == ^group.id and c.status == "active"
      )

    assignments =
      Map.new(conversations, fn conversation ->
        {conversation.giver_membership_id, conversation.receiver_membership_id}
      end)

    case Draw.repair(assignments, target.id) do
      {:ok, _repaired, %{giver_id: giver_id, receiver_id: receiver_id}} ->
        if map_size(assignments) == 3 and not Keyword.get(opts, :confirm_two_left, false) do
          Repo.rollback(:confirm_two_left)
        else
          now = DateTime.utc_now(:second)

          closing_ids =
            Repo.all(
              from c in Conversation,
                where:
                  c.group_id == ^group.id and c.status == "active" and
                    (c.giver_membership_id == ^target.id or c.receiver_membership_id == ^target.id),
                select: c.id
            )

          Enum.each(closing_ids, fn conversation_id ->
            insert_system_message!(
              conversation_id,
              system_message(
                group,
                "Esta conversación se ha cerrado porque alguien abandonó el grupo."
              )
            )
          end)

          from(c in Conversation, where: c.id in ^closing_ids)
          |> Repo.update_all(set: [status: "closed", closed_reason: "abandono", updated_at: now])

          {:ok, conversation} =
            %Conversation{}
            |> Conversation.changeset(%{
              group_id: group.id,
              giver_membership_id: giver_id,
              receiver_membership_id: receiver_id
            })
            |> Repo.insert()

          insert_system_message!(
            conversation.id,
            system_message(
              group,
              "Esta conversación se reasignó porque alguien abandonó el grupo."
            )
          )

          {:ok, updated} = Repo.update(Membership.status_changeset(target, new_status))
          delete_exclusions_of(target.id)

          Enum.each([giver_id, receiver_id], fn membership_id ->
            enqueue_notification(%{
              group_id: group.id,
              membership_id: membership_id,
              kind: "reassigned",
              dedup_key: "reassigned:#{conversation.id}:#{membership_id}",
              payload: %{group_name: group.name}
            })
          end)

          {:ok, invitation_dto(updated),
           [
             :memberships_updated,
             {:access_revoked, %{membership_id: target.id}},
             {:conversation_updated, %{conversation_id: conversation.id}}
           ]}
        end

      {:error, reason} when reason in [:reciprocal_cycle, :too_few_participants] ->
        Repo.rollback(reason)

      {:error, :leaver_not_found} ->
        Repo.rollback(:leaver_not_found)
    end
  end

  ### ------------------------------------------------------------------ ###
  ###  Queries y validaciones internas                                    ###
  ### ------------------------------------------------------------------ ###

  defp require_creator(%Group{creator_user_id: creator_id}, %User{id: user_id}) do
    if creator_id == user_id, do: :ok, else: {:error, :only_creator}
  end

  defp require_status(%Group{status: status}, allowed) when is_list(allowed) do
    if status in allowed do
      :ok
    else
      case status do
        "sorteado" -> {:error, :already_drawn}
        "cancelado" -> {:error, :group_cancelled}
        _ -> {:error, :invalid_status}
      end
    end
  end

  defp reject_own_email(emails, %User{} = user) do
    own_email = Membership.normalize_email(user.email)

    if own_email in emails do
      {:error, :self_invite}
    else
      :ok
    end
  end

  # Puede invitar: el creador siempre; si no, miembro aceptado con
  # permiso `can_invite` otorgado por el creador. Nada de expulsar ni
  # resto de poderes: eso sigue siendo solo del creador.
  defp require_invite_rights(%Group{creator_user_id: creator_id}, %User{id: user_id})
       when creator_id == user_id,
       do: :ok

  defp require_invite_rights(%Group{} = group, %User{} = user) do
    case Repo.get_by(Membership, group_id: group.id, user_id: user.id, status: "aceptada") do
      %Membership{can_invite: true} -> :ok
      _ -> {:error, :cannot_invite}
    end
  end

  # Membresía que autoriza a ver el grupo: la activa de la cuenta
  # (vinculada por user_id) o, si no, la invitación pendiente cuyo email
  # coincide exactamente (cuenta creada tras invitar, aún sin aceptar).
  # Una membresía terminal vinculada (expulsada tras cambiar el email) no
  # tapa una invitación nueva al email actual (ver respond_invitation/3).
  # Terceros: nil → :not_found.
  defp find_membership_for_view(group, user) do
    Repo.one(
      from m in Membership,
        where:
          m.group_id == ^group.id and
            ((m.user_id == ^user.id and m.status in ["aceptada", "pendiente"]) or
               (m.status == "pendiente" and m.email == ^Membership.normalize_email(user.email))),
        order_by: [desc: coalesce(m.user_id == ^user.id, false)],
        limit: 1
    )
  end

  defp accepted_memberships(group_id) do
    Repo.all(
      from m in Membership,
        where: m.group_id == ^group_id and m.status == "aceptada",
        order_by: m.joined_at
    )
  end

  defp accepted_count(group_id) do
    Repo.one(
      from m in Membership,
        where: m.group_id == ^group_id and m.status == "aceptada",
        select: count(m.id)
    )
  end

  defp pending_count(group_id) do
    Repo.one(
      from m in Membership,
        where: m.group_id == ^group_id and m.status == "pendiente",
        select: count(m.id)
    )
  end

  defp exclusion_pairs(group_id) do
    Repo.all(from e in Exclusion, where: e.group_id == ^group_id)
    |> Enum.map(&{&1.giver_membership_id, &1.receiver_membership_id})
  end

  defp delete_exclusions_of(membership_id) do
    Repo.delete_all(
      from e in Exclusion,
        where:
          e.giver_membership_id == ^membership_id or e.receiver_membership_id == ^membership_id
    )
  end

  defp exclusion_dto(%Exclusion{} = exclusion) do
    %{
      id: exclusion.id,
      giver_membership_id: exclusion.giver_membership_id,
      receiver_membership_id: exclusion.receiver_membership_id
    }
  end

  defp compute_draw_readiness(%Group{} = group) do
    accepted = accepted_memberships(group.id)
    pending = pending_count(group.id)
    base = %{accepted_count: length(accepted), pending_count: pending}

    cond do
      group.status == "sorteado" ->
        Map.merge(base, %{can_draw: false, reason: :already_drawn, hint_exclusion_ids: []})

      group.status != "invitando" ->
        Map.merge(base, %{can_draw: false, reason: :group_cancelled, hint_exclusion_ids: []})

      length(accepted) < 3 ->
        Map.merge(base, %{can_draw: false, reason: :min_members, hint_exclusion_ids: []})

      pending > 0 ->
        Map.merge(base, %{can_draw: false, reason: :pending_invites, hint_exclusion_ids: []})

      true ->
        member_ids = Enum.map(accepted, & &1.id)
        exclusions = Repo.all(from e in Exclusion, where: e.group_id == ^group.id)
        pairs = Enum.map(exclusions, &{&1.giver_membership_id, &1.receiver_membership_id})

        if Draw.feasible?(member_ids, pairs) do
          Map.merge(base, %{can_draw: true, reason: nil, hint_exclusion_ids: []})
        else
          # Pistas: recomputar factibilidad por cada bloqueo es O(V·E) por
          # exclusión; con más de @hint_candidate_limit exclusiones el coste
          # no compensa y se devuelve la razón sin pista (el sorteo sigue
          # protegido por draw/2).
          hint =
            exclusions
            |> Enum.take(@hint_candidate_limit)
            |> Enum.filter(fn exclusion ->
              Draw.feasible?(
                member_ids,
                List.delete(
                  pairs,
                  {exclusion.giver_membership_id, exclusion.receiver_membership_id}
                )
              )
            end)
            |> Enum.map(& &1.id)

          Map.merge(base, %{can_draw: false, reason: :draw_infeasible, hint_exclusion_ids: hint})
        end
    end
  end

  defp conversation_summaries(group, me) do
    conversations =
      Repo.all(
        from c in Conversation,
          where:
            c.group_id == ^group.id and
              (c.giver_membership_id == ^me.id or c.receiver_membership_id == ^me.id)
      )

    giving_receiver_ids =
      conversations
      |> Enum.filter(&(&1.giver_membership_id == me.id and &1.status == "active"))
      |> Enum.map(& &1.receiver_membership_id)
      |> Enum.uniq()

    peers =
      if giving_receiver_ids == [] do
        %{}
      else
        Repo.all(
          from m in Membership,
            left_join: u in User,
            on: u.id == m.user_id,
            where: m.id in ^giving_receiver_ids,
            select: %{id: m.id, name: u.name, secret_color: m.secret_color}
        )
        |> Map.new(&{&1.id, &1})
      end

    Enum.map(conversations, fn conversation ->
      if conversation.giver_membership_id == me.id and conversation.status == "active" do
        peer = peers[conversation.receiver_membership_id]

        %{
          id: conversation.id,
          side: :giving,
          status: conversation.status,
          closed_reason: conversation.closed_reason,
          label:
            case group.mode do
              "clasica" -> peer && peer.name
              "ciega" -> peer && peer.secret_color
            end
        }
      else
        %{
          id: conversation.id,
          side: Conversation.side(conversation, me.id),
          status: conversation.status,
          closed_reason: conversation.closed_reason,
          label: nil
        }
      end
    end)
  end

  defp insert_system_message!(conversation_id, body) do
    %Message{}
    |> Message.system_changeset(conversation_id, body)
    |> Repo.insert!()
  end

  defp announce_exchange_change?(%Group{} = old_group, %Group{} = new_group) do
    new_group.status == "sorteado" and new_group.date_enabled and
      (old_group.exchange_date != new_group.exchange_date or
         old_group.exchange_place != new_group.exchange_place)
  end

  defp announce_exchange_change(%Group{} = group) do
    date = group.exchange_date && Date.to_iso8601(group.exchange_date)
    parts = Enum.reject([date, group.exchange_place], &is_nil/1)

    body =
      system_message(
        group,
        "La fecha/lugar de entrega ha cambiado: %{details}",
        details: Enum.join(parts, " · ")
      )

    Repo.all(
      from c in Conversation,
        where: c.group_id == ^group.id and c.status == "active",
        select: c.id
    )
    |> Enum.each(&insert_system_message!(&1, body))
  end

  # Los mensajes de sistema se PERSISTEN en la conversación: se traducen
  # al crearse, en el idioma del grupo (no en el del proceso llamante),
  # y quedan congelados como histórico.
  defp system_message(%Group{} = group, msgid, bindings \\ %{}) do
    backend = QuienEsMiAmigoInvisibleWeb.Gettext
    previous = Gettext.get_locale(backend)
    Gettext.put_locale(backend, group.locale || "es")

    translated =
      try do
        Gettext.gettext(backend, msgid, bindings)
      after
        Gettext.put_locale(backend, previous)
      end

    translated
  end

  defp wishlist_editable?(%Group{} = group) do
    alive? =
      group.status == "invitando" or (group.status == "sorteado" and is_nil(group.archived_at))

    alive? and not date_passed?(group)
  end

  # La fecha solo vence la wishlist cuando la fecha está activada: una
  # exchange_date huérfana (date_enabled apagado después) no bloquea.
  defp date_passed?(%Group{date_enabled: true, exchange_date: %Date{} = date}) do
    Date.compare(Date.utc_today(), date) == :gt
  end

  defp date_passed?(%Group{}), do: false

  defp enqueue_notification(attrs) do
    changeset = Notification.changeset(%Notification{}, attrs)

    case Repo.insert(changeset, on_conflict: :nothing, conflict_target: :dedup_key) do
      {:ok, notification} ->
        notification

      {:error, changeset} ->
        Repo.rollback(changeset)
    end
  end

  defp valid_email?(email) do
    is_binary(email) and String.match?(email, ~r/^[^@,;\s]+@[^@,;\s]+$/) and
      String.length(email) <= 160
  end

  defp obfuscate_email(email) when is_binary(email) do
    case String.split(email, "@") do
      [local, domain] ->
        prefix_len = if String.length(local) >= 3, do: 2, else: 1
        "#{String.slice(local, 0, prefix_len)}***@#{domain}"

      _ ->
        "***"
    end
  end
end
