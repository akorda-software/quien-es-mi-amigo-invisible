defmodule QuienEsMiAmigoInvisible.QuickDraws do
  @moduledoc """
  Sorteo rápido: amigo invisible sin cuentas, sin emails y sin chat.

  Flujo:

    1. Alguien crea el sorteo con un nombre y una lista de nombres. Se
       sortea en el servidor en ese momento (derangement de
       `Groups.Draw`, nadie se regala a sí mismo) y no se puede repetir
       ni cambiar.
    2. Se comparte el enlace público `/s/<slug>`. Ahí se ven los datos,
       los nombres y quién ha descubierto ya el suyo, pero nunca a quién
       regala nadie.
    3. Cada persona elige su nombre **una sola vez** (`claim/2`): recibe
       a quién regala y una clave secreta que guarda su navegador
       (`restore/2` lo vuelve a enseñar). Un nombre ya descubierto no se
       puede volver a descubrir: si alguien mira el de otro, su dueño lo
       notará al intentarlo.
    4. Quien lo creó tiene una clave de organizador (`admin_key`) para
       liberar un nombre (si alguien pierde el móvil o se equivoca) y
       borrar el sorteo. No ve las parejas.

  Las claves (organizador y participante) solo se guardan como hash
  SHA-256: son aleatorias de 192 bits, así que no hace falta más.

  Los sorteos se borran solos a partir de `expires_on` (`purge_expired/1`,
  lo llama `QuickDraws.Janitor`).
  """

  import Ecto.Query

  alias Ecto.Multi
  alias QuienEsMiAmigoInvisible.Groups.Draw
  alias QuienEsMiAmigoInvisible.QuickDraws.{Participant, QuickDraw}
  alias QuienEsMiAmigoInvisible.Repo

  @pubsub QuienEsMiAmigoInvisible.PubSub

  # Días que se conserva el sorteo tras la fecha de entrega, o desde que
  # se crea si no tiene fecha.
  @keep_after_date_days 60
  @keep_without_date_days 180
  # Tope para fechas muy lejanas (9999-12-31): dos años y pico.
  @max_keep_days 2 * 365 + 60

  @type public_participant :: %{id: binary(), name: String.t(), claimed?: boolean()}
  @type reveal :: %{me: %{id: binary(), name: String.t()}, receiver: String.t()}

  ## Crear

  @doc "Changeset para el formulario de creación."
  def change_draw(attrs \\ %{}) do
    QuickDraw.create_changeset(%QuickDraw{}, attrs)
  end

  # Límite de creación por conexión (huella de la IP): preventivo, contra
  # bots que creen sorteos en bucle. Una familia o una oficina detrás de
  # la misma IP no llega ni de lejos.
  @max_per_hour 10
  @max_per_day 30

  @doc """
  Crea y sortea respetando los bloqueos. Devuelve
  `{:ok, %{draw: draw, admin_key: key}}`: la clave del organizador solo se
  conoce aquí (se guarda su hash).

  Errores: `{:error, changeset}` y `{:error, :rate_limited}` (demasiados
  sorteos desde la misma conexión).

  Opciones:

    * `:locale` — `"es"` o `"en"`, idioma del dominio;
    * `:client_key` — huella de la conexión (HMAC de la IP) para el límite;
      sin ella no se limita;
    * `:today` — para calcular la caducidad (por defecto hoy en UTC).
  """
  def create_draw(attrs, opts \\ []) do
    changeset = QuickDraw.create_changeset(%QuickDraw{}, attrs)
    client_key = opts[:client_key]

    with {:ok, draw} <- Ecto.Changeset.apply_action(changeset, :insert) do
      today = Keyword.get(opts, :today, Date.utc_today())
      admin_key = random_key()

      names = QuickDraw.participant_names(draw.participants)
      ids = Enum.map(names, fn _ -> Ecto.UUID.generate() end)

      exclusions =
        names
        |> QuickDraw.exclusion_pairs(draw.exclusions)
        |> Enum.map(fn {giver, receiver} -> {Enum.at(ids, giver), Enum.at(ids, receiver)} end)

      # El changeset ya comprobó que hay sorteo posible.
      {:ok, assignments} = Draw.draw(ids, exclusions)

      draw_changeset =
        changeset
        |> Ecto.Changeset.put_change(:slug, random_slug())
        |> Ecto.Changeset.put_change(:admin_key_hash, hash(admin_key))
        |> Ecto.Changeset.put_change(:locale, valid_locale(opts[:locale]))
        |> Ecto.Changeset.put_change(:expires_on, expires_on(draw.exchange_date, today))
        |> Ecto.Changeset.put_change(:creator_key, client_key)
        |> Ecto.Changeset.unique_constraint(:slug)

      Multi.new()
      |> Multi.run(:rate, fn repo, _changes -> check_rate(repo, client_key) end)
      |> Multi.insert(:draw, draw_changeset)
      |> Multi.run(:participants, fn repo, %{draw: draw} ->
        rows =
          names
          |> Enum.zip(ids)
          |> Enum.with_index()
          |> Enum.map(fn {{name, id}, position} ->
            %{
              id: id,
              quick_draw_id: draw.id,
              name: name,
              position: position,
              receiver_id: Map.fetch!(assignments, id)
            }
          end)

        {count, _} = repo.insert_all(Participant, rows)
        {:ok, count}
      end)
      |> Repo.transaction()
      |> case do
        {:ok, %{draw: draw}} ->
          {:ok, %{draw: %{draw | participants: [], exclusions: []}, admin_key: admin_key}}

        {:error, :rate, :rate_limited, _} ->
          {:error, :rate_limited}

        {:error, :draw, changeset, _} ->
          {:error, changeset}
      end
    end
  end

  # Dentro de la transacción y con un candado por conexión: varias
  # peticiones a la vez desde la misma IP no se cuelan entre la cuenta y
  # el INSERT.
  defp check_rate(_repo, nil), do: {:ok, :unlimited}

  defp check_rate(repo, client_key) when is_binary(client_key) do
    <<lock_id::signed-64, _rest::binary>> = client_key
    repo.query!("SELECT pg_advisory_xact_lock($1)", [lock_id])

    %{hour: hour, day: day} =
      repo.one(
        from d in QuickDraw,
          where: d.creator_key == ^client_key and d.inserted_at > ago(1, "day"),
          select: %{
            hour: filter(count(d.id), d.inserted_at > ago(1, "hour")),
            day: count(d.id)
          }
      )

    if hour >= @max_per_hour or day >= @max_per_day,
      do: {:error, :rate_limited},
      else: {:ok, :allowed}
  end

  ## Ver

  @doc """
  Datos públicos del sorteo `slug` (lo que ve cualquiera con el enlace), o
  `nil` si no existe. Nunca incluye a quién regala nadie.
  """
  def get_public(slug) when is_binary(slug) do
    case Repo.get_by(QuickDraw, slug: slug) do
      nil -> nil
      draw -> public_view(draw)
    end
  end

  def get_public(_slug), do: nil

  defp public_view(%QuickDraw{} = draw) do
    participants =
      Repo.all(
        from p in Participant,
          where: p.quick_draw_id == ^draw.id,
          order_by: p.position,
          select: %{id: p.id, name: p.name, claimed?: not is_nil(p.claimed_at)}
      )

    %{
      id: draw.id,
      slug: draw.slug,
      name: draw.name,
      budget_amount: draw.budget_amount,
      budget_currency: draw.budget_currency,
      exchange_date: draw.exchange_date,
      exchange_place: draw.exchange_place,
      notes: draw.notes,
      locale: draw.locale,
      expires_on: draw.expires_on,
      inserted_at: draw.inserted_at,
      share_image_key: draw.share_image_key,
      participants: participants
    }
  end

  @max_summaries 30

  @doc """
  Resumen de los sorteos `slugs` que existen (para la lista «tus sorteos»
  que guarda cada navegador): `%{slug => %{name, exchange_date, people,
  claimed}}`. Los que ya no existen no aparecen. Como mucho #{@max_summaries}.
  """
  def summaries(slugs) when is_list(slugs) do
    slugs =
      slugs
      |> Enum.filter(&(is_binary(&1) and byte_size(&1) in 1..64))
      |> Enum.uniq()
      |> Enum.take(@max_summaries)

    Repo.all(
      from d in QuickDraw,
        join: p in Participant,
        on: p.quick_draw_id == d.id,
        where: d.slug in ^slugs,
        group_by: d.id,
        select:
          {d.slug,
           %{
             name: d.name,
             exchange_date: d.exchange_date,
             people: count(p.id),
             claimed: count(p.claimed_at)
           }}
    )
    |> Map.new()
  end

  def summaries(_slugs), do: %{}

  ## Descubrir

  @doc """
  Descubre el nombre `participant_id`: solo funciona una vez por nombre.

  `{:ok, %{secret: clave, me: %{id, name, wishlist}, receiver: nombre,
  receiver_wishlist: texto}}`. La clave
  es lo único que permite volver a verlo (`restore/2`). Errores:
  `{:error, :not_found}` y `{:error, :already_claimed}`.
  """
  def claim(slug, participant_id) do
    secret = random_key()
    now = DateTime.utc_now(:second)

    with {:ok, participant_id} <- Ecto.UUID.cast(participant_id),
         %QuickDraw{id: draw_id} <- Repo.get_by(QuickDraw, slug: slug) do
      query =
        from p in Participant,
          where: p.id == ^participant_id and p.quick_draw_id == ^draw_id,
          where: is_nil(p.claimed_at),
          select: p

      case Repo.update_all(query, set: [claim_hash: hash(secret), claimed_at: now]) do
        {1, [participant]} ->
          broadcast(draw_id, :changed)
          {:ok, Map.put(reveal(participant), :secret, secret)}

        {0, _} ->
          if Repo.exists?(
               from p in Participant,
                 where: p.id == ^participant_id and p.quick_draw_id == ^draw_id
             ),
             do: {:error, :already_claimed},
             else: {:error, :not_found}
      end
    else
      _ -> {:error, :not_found}
    end
  end

  @doc """
  Vuelve a enseñar lo descubierto con la clave del participante.
  `{:ok, %{me, receiver, receiver_wishlist}}` o `{:error, :invalid}` (clave errónea, nombre
  liberado por el organizador o sorteo borrado).
  """
  def restore(slug, secret) when is_binary(slug) and is_binary(secret) and secret != "" do
    query =
      from p in Participant,
        join: d in QuickDraw,
        on: d.id == p.quick_draw_id,
        where: d.slug == ^slug and p.claim_hash == ^hash(secret)

    case Repo.one(query) do
      nil -> {:error, :invalid}
      participant -> {:ok, reveal(participant)}
    end
  end

  def restore(_slug, _secret), do: {:error, :invalid}

  # Lo que ve quien descubrió `participant`: su nombre y su lista, y a
  # quién regala con la lista de esa persona.
  defp reveal(%Participant{} = participant) do
    receiver = Repo.get!(Participant, participant.receiver_id)

    %{
      me: %{id: participant.id, name: participant.name, wishlist: participant.wishlist},
      receiver: receiver.name,
      receiver_wishlist: receiver.wishlist
    }
  end

  @doc """
  Guarda la lista de deseos de quien tiene la clave `secret` (la verá
  quien le regala). Texto vacío la borra. `{:ok, wishlist | nil}`,
  `{:error, :invalid}` (clave que ya no vale) o `{:error, changeset}`.
  """
  def update_wishlist(slug, secret, attrs)
      when is_binary(slug) and is_binary(secret) and secret != "" and is_map(attrs) do
    query =
      from p in Participant,
        join: d in QuickDraw,
        on: d.id == p.quick_draw_id,
        where: d.slug == ^slug and p.claim_hash == ^hash(secret)

    # El UPDATE vuelve a exigir la clave: si el organizador libera el
    # nombre entre medias, no se escribe sobre el nombre ya libre.
    with %Participant{} = participant <- Repo.one(query),
         {:ok, %{wishlist: wishlist}} <-
           participant
           |> Participant.wishlist_changeset(attrs)
           |> Ecto.Changeset.apply_action(:update),
         {1, _} <-
           Repo.update_all(
             from(p in Participant,
               where: p.id == ^participant.id and p.claim_hash == ^hash(secret)
             ),
             set: [wishlist: wishlist]
           ) do
      broadcast(participant.quick_draw_id, :changed)
      {:ok, wishlist}
    else
      nil -> {:error, :invalid}
      {0, _} -> {:error, :invalid}
      {:error, changeset} -> {:error, changeset}
    end
  end

  def update_wishlist(_slug, _secret, _attrs), do: {:error, :invalid}

  @doc "Lista de deseos vacía para el formulario."
  def change_wishlist(wishlist) do
    Participant.wishlist_changeset(%Participant{wishlist: wishlist}, %{})
  end

  ## Organizar

  @doc "¿Es `admin_key` la clave del organizador de `slug`?"
  def admin?(slug, admin_key) do
    match?({:ok, _}, fetch_admin(slug, admin_key))
  end

  ## Vista previa al compartir

  @max_share_image_bytes 400_000

  @doc """
  Guarda la imagen de vista previa del enlace (PNG 1200×630 que dibuja el
  navegador de quien organiza: el servidor no tiene con qué dibujar
  texto). `key` resume lo que muestra, para rehacerla si cambia. Solo el
  organizador. `:ok` o `{:error, :unauthorized | :invalid_image}`.
  """
  def put_share_image(slug, admin_key, png, key) do
    with :ok <- validate_share_image(png, key),
         {:ok, draw} <- fetch_admin(slug, admin_key) do
      {1, _} =
        Repo.update_all(from(d in QuickDraw, where: d.id == ^draw.id),
          set: [share_image: png, share_image_key: key]
        )

      :ok
    end
  end

  # PNG de verdad (firma y cabecera IHDR), 1200×630 y de tamaño razonable.
  defp validate_share_image(
         <<137, 80, 78, 71, 13, 10, 26, 10, _len::32, "IHDR", 1200::32, 630::32, _rest::binary>> =
           png,
         key
       )
       when byte_size(png) <= @max_share_image_bytes and is_binary(key) and
              byte_size(key) in 1..64,
       do: :ok

  defp validate_share_image(_png, _key), do: {:error, :invalid_image}

  @doc "Imagen de vista previa de un sorteo: `{:ok, png}` o `:error`."
  def share_image(slug) when is_binary(slug) do
    query =
      from d in QuickDraw,
        where: d.slug == ^slug and not is_nil(d.share_image),
        select: d.share_image

    case Repo.one(query) do
      nil -> :error
      png -> {:ok, png}
    end
  end

  def share_image(_slug), do: :error

  @doc """
  Libera un nombre ya descubierto: su clave deja de valer y se puede
  volver a descubrir (p. ej. alguien perdió el móvil). Solo el
  organizador. `:ok` o `{:error, :unauthorized | :not_found}`.
  """
  def release(slug, admin_key, participant_id) do
    with {:ok, draw} <- fetch_admin(slug, admin_key),
         {:ok, participant_id} <- cast_id(participant_id) do
      query =
        from p in Participant, where: p.id == ^participant_id and p.quick_draw_id == ^draw.id

      # Quien lo descubra después empieza con la lista vacía.
      case Repo.update_all(query, set: [claim_hash: nil, claimed_at: nil, wishlist: nil]) do
        {1, _} ->
          broadcast(draw.id, :changed)
          :ok

        {0, _} ->
          {:error, :not_found}
      end
    end
  end

  @doc "Borra el sorteo entero. Solo el organizador."
  def delete_draw(slug, admin_key) do
    with {:ok, draw} <- fetch_admin(slug, admin_key) do
      Repo.delete!(draw)
      broadcast(draw.id, :deleted)
      :ok
    end
  end

  defp fetch_admin(slug, admin_key)
       when is_binary(slug) and is_binary(admin_key) and admin_key != "" do
    case Repo.get_by(QuickDraw, slug: slug) do
      %QuickDraw{admin_key_hash: stored} = draw ->
        if Plug.Crypto.secure_compare(stored, hash(admin_key)),
          do: {:ok, draw},
          else: {:error, :unauthorized}

      nil ->
        {:error, :unauthorized}
    end
  end

  defp fetch_admin(_slug, _admin_key), do: {:error, :unauthorized}

  defp cast_id(id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> {:ok, id}
      :error -> {:error, :not_found}
    end
  end

  ## Caducidad

  @doc "Día a partir del cual se borra un sorteo."
  def expires_on(nil, today), do: Date.add(today, @keep_without_date_days)

  def expires_on(%Date{} = exchange_date, today) do
    expires = [exchange_date, today] |> Enum.max(Date) |> Date.add(@keep_after_date_days)
    Enum.min([expires, Date.add(today, @max_keep_days)], Date)
  end

  @doc "Borra los sorteos caducados. Devuelve cuántos."
  def purge_expired(today \\ Date.utc_today()) do
    {count, _} = Repo.delete_all(from d in QuickDraw, where: d.expires_on <= ^today)
    count
  end

  ## Tiempo real

  @doc """
  Avisos del sorteo a la página abierta: `{:quick_draw, :changed}` (alguien
  descubrió o se liberó un nombre) y `{:quick_draw, :deleted}`.
  """
  def subscribe(draw_id), do: Phoenix.PubSub.subscribe(@pubsub, topic(draw_id))

  defp broadcast(draw_id, event),
    do: Phoenix.PubSub.broadcast(@pubsub, topic(draw_id), {:quick_draw, event})

  defp topic(draw_id), do: "quick_draw:#{draw_id}"

  ## Claves

  defp random_key, do: :crypto.strong_rand_bytes(24) |> Base.url_encode64(padding: false)
  defp random_slug, do: :crypto.strong_rand_bytes(9) |> Base.url_encode64(padding: false)
  defp hash(key), do: :crypto.hash(:sha256, key)

  defp valid_locale(locale) when locale in ~w(es en), do: locale
  defp valid_locale(_locale), do: "es"
end
