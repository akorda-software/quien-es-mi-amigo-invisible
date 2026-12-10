defmodule QuienEsMiAmigoInvisible.LogRedactorTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog

  alias QuienEsMiAmigoInvisible.LogRedactor

  @form "user%5Bname%5D=Ana&user%5Bemail%5D=ana%40example.com&user%5Bpassword%5D=s3cr3t-Pass&user%5Bpassword_confirmation%5D=s3cr3t-Pass"

  describe "redact_string/1" do
    test "tapa las contraseñas de un formulario codificado y conserva el resto" do
      redacted = LogRedactor.redact_string(@form)

      refute redacted =~ "s3cr3t-Pass"
      assert redacted =~ "user%5Bname%5D=Ana"
      assert redacted =~ "user%5Bemail%5D=ana%40example.com"
      assert redacted =~ "user%5Bpassword%5D=[FILTERED]"
      assert redacted =~ "user%5Bpassword_confirmation%5D=[FILTERED]"
    end

    test "tapa mapas inspeccionados, JSON y keywords" do
      text =
        ~s(%{"current_password" => "s3cr3t-\\"Pass", "name" => "Ana"} ) <>
          ~s({"password":"s3cr3t-Pass"} [password: "s3cr3t-Pass", name: "Ana"])

      redacted = LogRedactor.redact_string(text)

      refute redacted =~ "s3cr3t"
      assert redacted =~ ~s("current_password" => "[FILTERED]")
      assert redacted =~ ~s("name" => "Ana")
      assert redacted =~ ~s("password":"[FILTERED]")
      assert redacted =~ ~s(password: "[FILTERED]", name: "Ana")
    end

    test "tapa valores truncados por inspect" do
      refute LogRedactor.redact_string(~s("password" => "s3cr3t-Pa...)) =~ "s3cr3t"
    end

    test "no toca textos sin contraseñas" do
      text = ~s(GET /users/log-in?redirect=/groups "name" => "Ana")
      assert LogRedactor.redact_string(text) == text
    end
  end

  describe "redact/1" do
    test "tapa claves de contraseña en mapas, structs y tuplas anidados" do
      term =
        {:error,
         %Phoenix.Socket.Message{
           topic: "lv:1",
           event: "event",
           payload: %{"event" => "save", "value" => @form}
         }, [%{"password_confirmation" => "s3cr3t-Pass", password: "s3cr3t-Pass", name: "Ana"}]}

      redacted = LogRedactor.redact(term)

      refute inspect(redacted, limit: :infinity) =~ "s3cr3t"
      assert {:error, %Phoenix.Socket.Message{topic: "lv:1"}, [%{name: "Ana"}]} = redacted
    end
  end

  test "un proceso que se cae con el formulario de registro no filtra la contraseña al log" do
    pid = start_supervised!(Supervisor.child_spec({Agent, fn -> :ok end}, restart: :temporary))
    ref = Process.monitor(pid)

    log =
      capture_log(fn ->
        message = %Phoenix.Socket.Message{
          topic: "lv:phx-test",
          event: "event",
          payload: %{"event" => "save", "type" => "form", "value" => @form}
        }

        # El Agent no sabe tratar este cast y se cae: el informe incluye el
        # formulario como "Last message", igual que la LiveView de registro.
        GenServer.cast(pid, message)
        assert_receive {:DOWN, ^ref, :process, ^pid, _reason}, 2_000
      end)

    assert log =~ "Last message"
    refute log =~ "s3cr3t-Pass"
    assert log =~ "user%5Bpassword%5D=[FILTERED]"
  end
end
