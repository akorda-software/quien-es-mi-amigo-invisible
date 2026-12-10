defmodule QuienEsMiAmigoInvisible.Push.WebPush do
  @moduledoc """
  Web Push sin dependencias: cifrado del mensaje (RFC 8291, `aes128gcm`
  de RFC 8188) y autenticación del servidor con VAPID (RFC 8292), con
  `:crypto` y `Req`.

  Las claves VAPID son un par P-256 en base64url sin relleno: la pública
  (65 bytes sin comprimir) la usa el navegador al suscribirse y la
  privada (32 bytes) firma el JWT de cada envío. Se generan con
  `mix push.gen_vapid`.
  """

  @record_size 4096
  @jwt_ttl_seconds 12 * 60 * 60

  @type subscription :: %{endpoint: String.t(), p256dh: String.t(), auth: String.t()}
  @type vapid :: %{public_key: String.t(), private_key: String.t(), subject: String.t()}

  @doc """
  Envía `payload` (binario, normalmente JSON) a una suscripción.

  Devuelve `{:ok, status}` si el servicio de push lo acepta, `{:error,
  :gone}` si la suscripción ya no existe (404/410: hay que borrarla) o
  `{:error, reason}` en otro caso. `opts[:ttl]` en segundos (por defecto
  un día) y `opts[:req_options]` se pasan a `Req` (tests: `plug:`).
  """
  @spec send(subscription(), binary(), vapid(), keyword()) ::
          {:ok, pos_integer()} | {:error, term()}
  def send(subscription, payload, vapid, opts \\ []) do
    body = encrypt(payload, decode64(subscription.p256dh), decode64(subscription.auth))
    jwt = vapid_jwt(subscription.endpoint, vapid)

    headers = [
      {"authorization", "vapid t=#{jwt}, k=#{vapid.public_key}"},
      {"content-encoding", "aes128gcm"},
      {"content-type", "application/octet-stream"},
      {"ttl", Integer.to_string(Keyword.get(opts, :ttl, 86_400))},
      # Mensajes de chat: en Android, "normal" puede esperar al siguiente
      # despertar del modo reposo (Doze) y llegar con muchos minutos de retraso.
      {"urgency", "high"}
    ]

    req_options =
      Keyword.merge(
        [body: body, headers: headers, retry: false, receive_timeout: 10_000],
        Keyword.get(opts, :req_options, [])
      )

    case Req.post(subscription.endpoint, req_options) do
      {:ok, %Req.Response{status: status}} when status in 200..299 -> {:ok, status}
      {:ok, %Req.Response{status: status}} when status in [404, 410] -> {:error, :gone}
      {:ok, %Req.Response{status: status}} -> {:error, {:http, status}}
      {:error, exception} -> {:error, exception}
    end
  end

  @doc """
  Cifra `plaintext` para el navegador (RFC 8291). `ua_public` son los 65
  bytes de la clave `p256dh` y `auth_secret` los 16 de `auth`.

  `opts[:salt]` y `opts[:as_private_key]` fijan la sal y la clave efímera
  del servidor (solo para los vectores de prueba).
  """
  @spec encrypt(binary(), binary(), binary(), keyword()) :: binary()
  def encrypt(plaintext, ua_public, auth_secret, opts \\ []) do
    salt = Keyword.get_lazy(opts, :salt, fn -> :crypto.strong_rand_bytes(16) end)

    {as_public, as_private} =
      case Keyword.fetch(opts, :as_private_key) do
        {:ok, private} -> :crypto.generate_key(:ecdh, :prime256v1, private)
        :error -> :crypto.generate_key(:ecdh, :prime256v1)
      end

    ecdh_secret = :crypto.compute_key(:ecdh, ua_public, as_private, :prime256v1)

    key_info = "WebPush: info" <> <<0>> <> ua_public <> as_public
    ikm = hkdf(auth_secret, ecdh_secret, key_info, 32)

    cek = hkdf(salt, ikm, "Content-Encoding: aes128gcm" <> <<0>>, 16)
    nonce = hkdf(salt, ikm, "Content-Encoding: nonce" <> <<0>>, 12)

    # Un único registro: el delimitador 0x02 marca el último.
    {ciphertext, tag} =
      :crypto.crypto_one_time_aead(:aes_128_gcm, cek, nonce, plaintext <> <<2>>, <<>>, true)

    salt <>
      <<@record_size::unsigned-big-integer-size(32)>> <>
      <<byte_size(as_public)::unsigned-integer-size(8)>> <> as_public <> ciphertext <> tag
  end

  @doc """
  JWT VAPID (ES256) para el origen del endpoint de push.
  """
  @spec vapid_jwt(String.t(), vapid(), keyword()) :: String.t()
  def vapid_jwt(endpoint, vapid, opts \\ []) do
    %URI{scheme: scheme, host: host, port: port} = URI.parse(endpoint)
    default_port? = {scheme, port} in [{"https", 443}, {"http", 80}]
    audience = "#{scheme}://#{host}" <> if(default_port?, do: "", else: ":#{port}")

    now = Keyword.get_lazy(opts, :now, fn -> System.system_time(:second) end)

    header = encode64(JSON.encode!(%{typ: "JWT", alg: "ES256"}))

    claims =
      encode64(JSON.encode!(%{aud: audience, exp: now + @jwt_ttl_seconds, sub: vapid.subject}))

    signing_input = header <> "." <> claims

    der =
      :crypto.sign(:ecdsa, :sha256, signing_input, [
        decode64(vapid.private_key),
        :prime256v1
      ])

    signing_input <> "." <> encode64(der_to_raw(der))
  end

  @doc """
  Par de claves VAPID nuevo, en base64url: `%{public_key, private_key}`.
  """
  def generate_vapid_keys do
    {public, private} = :crypto.generate_key(:ecdh, :prime256v1)
    %{public_key: encode64(public), private_key: encode64(private)}
  end

  @doc false
  def encode64(bin), do: Base.url_encode64(bin, padding: false)

  @doc false
  def decode64(str), do: Base.url_decode64!(str, padding: false)

  # HKDF-SHA256 (RFC 5869) para longitudes <= 32: un solo bloque.
  defp hkdf(salt, ikm, info, length) do
    prk = :crypto.mac(:hmac, :sha256, salt, ikm)
    :crypto.mac(:hmac, :sha256, prk, info <> <<1>>) |> binary_part(0, length)
  end

  # ECDSA en DER (SEQUENCE de dos INTEGER) → r||s de 32 bytes cada uno (JWS).
  defp der_to_raw(<<0x30, _len, 0x02, r_len, rest::binary>>) do
    <<r::binary-size(^r_len), 0x02, s_len, s::binary-size(s_len)>> = rest
    fixed(r) <> fixed(s)
  end

  defp fixed(int) do
    int = int |> :binary.bin_to_list() |> Enum.drop_while(&(&1 == 0)) |> :binary.list_to_bin()
    :binary.copy(<<0>>, 32 - byte_size(int)) <> int
  end
end
