defmodule QuienEsMiAmigoInvisibleWeb.JoinHTML do
  @moduledoc "Página del enlace de invitación (`JoinController`)."

  use QuienEsMiAmigoInvisibleWeb, :html

  alias QuienEsMiAmigoInvisibleWeb.GroupComponents, as: GC

  embed_templates "join_html/*"
end
