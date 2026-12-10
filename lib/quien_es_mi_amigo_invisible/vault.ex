defmodule QuienEsMiAmigoInvisible.Vault do
  @moduledoc """
  Cifrado en reposo de los textos privados (mensajes de chat y wishlists)
  con AES-256-GCM (`:crypto`).

  Formato de cada valor cifrado:

      <<1, key_id, iv::binary-12, tag::binary-16, ciphertext::binary>>

    * `1`: versión del formato.
    * `key_id`: qué clave lo cifró (0–255). Permite rotar la clave: se
      cifra siempre con la actual y se descifra con la que diga el valor.
    * `iv`: aleatorio por valor (nunca se repite con la misma clave).
    * `tag`: autenticación: un valor manipulado no se descifra, falla.

  Configuración (`config :quien_es_mi_amigo_invisible, __MODULE__`):
  `keys: %{id => clave_de_32_bytes}` y `current: id`. En producción sale de
  `MESSAGE_ENCRYPTION_KEY` (64 caracteres hex, `openssl rand -hex 32`),
  ver `config/runtime.exs`.

  Protege copias de seguridad, volcados y accesos solo a la base de datos;
  no a quien controle el servidor de la app (ahí está la clave).
  """

  @version 1
  @aad "quien-es-mi-amigo-invisible:v1"
  @iv_bytes 12
  @tag_bytes 16

  @doc "Cifra un texto con la clave actual."
  @spec encrypt(binary()) :: binary()
  def encrypt(plaintext) when is_binary(plaintext) do
    {key_id, key} = current_key()
    iv = :crypto.strong_rand_bytes(@iv_bytes)

    {ciphertext, tag} =
      :crypto.crypto_one_time_aead(:aes_256_gcm, key, iv, plaintext, @aad, @tag_bytes, true)

    <<@version, key_id, iv::binary, tag::binary, ciphertext::binary>>
  end

  @doc "Descifra un valor de `encrypt/1`. `{:ok, texto}` o `:error`."
  @spec decrypt(binary()) :: {:ok, binary()} | :error
  def decrypt(
        <<@version, key_id, iv::binary-size(@iv_bytes), tag::binary-size(@tag_bytes),
          ciphertext::binary>>
      ) do
    with {:ok, key} <- key(key_id),
         plaintext when is_binary(plaintext) <-
           :crypto.crypto_one_time_aead(:aes_256_gcm, key, iv, ciphertext, @aad, tag, false) do
      {:ok, plaintext}
    else
      _ -> :error
    end
  end

  def decrypt(_value), do: :error

  defp config, do: Application.fetch_env!(:quien_es_mi_amigo_invisible, __MODULE__)

  defp current_key do
    id = Keyword.fetch!(config(), :current)
    {:ok, key} = key(id)
    {id, key}
  end

  defp key(id) do
    case Map.fetch(Keyword.fetch!(config(), :keys), id) do
      {:ok, <<_::binary-32>> = key} -> {:ok, key}
      _ -> :error
    end
  end
end
