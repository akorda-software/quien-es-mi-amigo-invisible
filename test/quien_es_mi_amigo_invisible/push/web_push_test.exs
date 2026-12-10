defmodule QuienEsMiAmigoInvisible.Push.WebPushTest do
  use ExUnit.Case, async: true

  alias QuienEsMiAmigoInvisible.Push.WebPush

  import WebPush, only: [decode64: 1, encode64: 1]

  describe "encrypt/4" do
    # RFC 8291, apéndice A.
    test "reproduce el vector de prueba del RFC 8291" do
      body =
        WebPush.encrypt(
          "When I grow up, I want to be a watermelon",
          decode64(
            "BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4"
          ),
          decode64("BTBZMqHH6r4Tts7J_aSIgg"),
          salt: decode64("DGv6ra1nlYgDCS1FRnbzlw"),
          as_private_key: decode64("yfWPiYE-n46HLnH0KqZOF1fJJU3MYrct3AELtAQ-oRw")
        )

      assert encode64(body) ==
               "DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A_yl95bQpu6cVPTpK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN"
    end
  end

  describe "vapid_jwt/3" do
    test "firma ES256 verificable con la clave pública y audiencia = origen del endpoint" do
      keys = WebPush.generate_vapid_keys()
      vapid = Map.put(keys, :subject, "mailto:support@akorda.es")

      jwt =
        WebPush.vapid_jwt("https://fcm.googleapis.com/fcm/send/abc123", vapid, now: 1_000)

      [header, claims, signature] = String.split(jwt, ".")

      assert %{"alg" => "ES256", "typ" => "JWT"} = JSON.decode!(decode64(header))

      assert %{
               "aud" => "https://fcm.googleapis.com",
               "exp" => 44_200,
               "sub" => "mailto:support@akorda.es"
             } = JSON.decode!(decode64(claims))

      <<r::binary-size(32), s::binary-size(32)>> = decode64(signature)

      assert :crypto.verify(:ecdsa, :sha256, header <> "." <> claims, raw_to_der(r, s), [
               decode64(keys.public_key),
               :prime256v1
             ])
    end
  end

  defp raw_to_der(r, s) do
    ints = der_int(r) <> der_int(s)
    <<0x30, byte_size(ints)>> <> ints
  end

  defp der_int(bytes) do
    bytes = bytes |> :binary.bin_to_list() |> Enum.drop_while(&(&1 == 0)) |> :binary.list_to_bin()
    bytes = if :binary.first(bytes) >= 0x80, do: <<0>> <> bytes, else: bytes
    <<0x02, byte_size(bytes)>> <> bytes
  end
end
