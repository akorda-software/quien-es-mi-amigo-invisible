defmodule QuienEsMiAmigoInvisibleWeb.StaticAssetsTest do
  use ExUnit.Case, async: true

  describe "app.js" do
    test "no streamea logs del servidor al navegador" do
      app_js = File.read!("assets/js/app.js")

      refute app_js =~ "enableServerLogs"
      refute app_js =~ "disableServerLogs"
    end
  end
end
