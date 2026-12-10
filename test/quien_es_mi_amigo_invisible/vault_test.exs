defmodule QuienEsMiAmigoInvisible.VaultTest do
  @moduledoc """
  Cifrado en reposo: AES-256-GCM con IV aleatorio, autenticado y con
  identificador de clave para poder rotarla.
  """

  # Cambia la configuración global del Vault en algunos tests.
  use QuienEsMiAmigoInvisible.DataCase, async: false

  import Ecto.Query

  alias QuienEsMiAmigoInvisible.AccountsFixtures
  alias QuienEsMiAmigoInvisible.Groups
  alias QuienEsMiAmigoInvisible.GroupsFixtures
  alias QuienEsMiAmigoInvisible.Repo
  alias QuienEsMiAmigoInvisible.Vault

  describe "encrypt/1 y decrypt/1" do
    test "ida y vuelta, también con emojis y saltos de línea" do
      text = "¿Talla M? 🎁\nNada de calcetines"
      assert {:ok, ^text} = text |> Vault.encrypt() |> Vault.decrypt()
    end

    test "el mismo texto se cifra distinto cada vez y no aparece en claro" do
      a = Vault.encrypt("secreto")
      b = Vault.encrypt("secreto")

      assert a != b
      refute a =~ "secreto"
    end

    test "un valor manipulado o ajeno no se descifra" do
      <<head::binary-30, byte, rest::binary>> = Vault.encrypt("hola, amigo invisible")
      tampered = <<head::binary, Bitwise.bxor(byte, 1), rest::binary>>

      assert Vault.decrypt(tampered) == :error
      assert Vault.decrypt("texto en claro") == :error
      assert Vault.decrypt(<<>>) == :error
    end

    test "tras rotar la clave se siguen leyendo los valores antiguos" do
      previous = Application.fetch_env!(:quien_es_mi_amigo_invisible, Vault)
      on_exit(fn -> Application.put_env(:quien_es_mi_amigo_invisible, Vault, previous) end)

      old = Vault.encrypt("antes de rotar")

      Application.put_env(:quien_es_mi_amigo_invisible, Vault,
        current: 2,
        keys: Map.put(previous[:keys], 2, :crypto.strong_rand_bytes(32))
      )

      new = Vault.encrypt("después de rotar")

      assert <<1, 2, _::binary>> = new
      assert {:ok, "antes de rotar"} = Vault.decrypt(old)
      assert {:ok, "después de rotar"} = Vault.decrypt(new)

      # Sin la clave antigua, lo antiguo ya no se puede leer.
      Application.put_env(:quien_es_mi_amigo_invisible, Vault,
        current: 2,
        keys: Map.take(Application.fetch_env!(:quien_es_mi_amigo_invisible, Vault)[:keys], [2])
      )

      assert Vault.decrypt(old) == :error
    end
  end

  describe "en la base de datos" do
    test "mensajes y wishlists se guardan cifrados y se leen en claro" do
      creator = AccountsFixtures.user_fixture()
      setup = GroupsFixtures.drawn_group(creator, 3, %{wishlist_enabled: true})
      giver = setup.creator
      conversation = GroupsFixtures.conversation_of!(giver.membership.id)
      scope = GroupsFixtures.scope(giver.user)

      {:ok, _} =
        Groups.send_message(scope, conversation.id, %{"body" => "Pista: le encanta el café"})

      {:ok, _} =
        Groups.update_wishlist(scope, setup.group.id, %{"wishlist" => "Libros de cocina"})

      [raw_body] =
        Repo.all(
          from m in "messages",
            where: m.conversation_id == type(^conversation.id, :binary_id),
            select: m.body
        )

      raw_wishlist =
        Repo.one(
          from m in "memberships",
            where: m.id == type(^giver.membership.id, :binary_id),
            select: m.wishlist
        )

      refute raw_body =~ "café"
      refute raw_wishlist =~ "cocina"

      assert {:ok, %{messages: [%{body: "Pista: le encanta el café"}]}} =
               Groups.list_messages(scope, conversation.id)

      assert {:ok, %{me: %{wishlist: "Libros de cocina"}}} =
               Groups.get_group_view(scope, setup.group.id)
    end
  end
end
