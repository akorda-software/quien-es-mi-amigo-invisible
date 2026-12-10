defmodule QuienEsMiAmigoInvisible.PushTestAdapter do
  @moduledoc """
  Adaptador de Req para los tests de Web Push: no sale a la red, envía la
  petición tal cual al proceso que la hace (`{:push_request, request}`) y
  responde con el estado guardado en `Process.put(:push_test_status, n)`
  (201 por defecto). Con `web_push: [async: false]` el envío corre en el
  proceso del test.
  """

  def run(request) do
    send(self(), {:push_request, request})
    {request, Req.Response.new(status: Process.get(:push_test_status, 201))}
  end
end
