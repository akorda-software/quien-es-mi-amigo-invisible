defmodule QuienEsMiAmigoInvisibleWeb.Router do
  use QuienEsMiAmigoInvisibleWeb, :router

  import QuienEsMiAmigoInvisibleWeb.UserAuth

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {QuienEsMiAmigoInvisibleWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :fetch_current_scope_for_user
  end

  pipeline :api do
    plug :accepts, ["json"]
  end

  scope "/", QuienEsMiAmigoInvisibleWeb do
    pipe_through :browser

    get "/", PageController, :home
    get "/privacidad", PageController, :privacy
    get "/terminos", PageController, :terms
    # Alias de rutas legales para el dominio en inglés (mismas páginas).
    get "/privacy", PageController, :privacy
    get "/terms", PageController, :terms
    # Salto de dominio ES ↔ EN (con handoff de sesión si procede).
    # Enlace de invitación a un grupo: se ve sin sesión (billete + crear
    # cuenta / entrar, con vuelta aquí); unirse (POST) exige sesión.
    get "/join/:token", JoinController, :show
    post "/join/:token", JoinController, :create

    get "/locale/switch", LocaleController, :switch
    get "/locale/handoff", LocaleController, :handoff
  end

  # Manifest de la web instalable (necesario para Web Push en iPhone). Sin
  # pipeline: no usa sesión y el navegador lo pide con Accept genérico.
  scope "/", QuienEsMiAmigoInvisibleWeb do
    get "/manifest.webmanifest", PageController, :manifest
    get "/robots.txt", SeoController, :robots
    get "/sitemap.xml", SeoController, :sitemap
    # Imagen de vista previa de un enlace de invitación (bots de redes).
    get "/join/:token/image.png", JoinController, :image
    # Imagen de vista previa de un sorteo rápido (bots de redes).
    get "/s/:slug/image.png", QuickDrawController, :image
  end

  # Other scopes may use custom stacks.
  # scope "/api", QuienEsMiAmigoInvisibleWeb do
  #   pipe_through :api
  # end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:quien_es_mi_amigo_invisible, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: QuienEsMiAmigoInvisibleWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end
  end

  ## Authentication routes

  scope "/", QuienEsMiAmigoInvisibleWeb do
    pipe_through [:browser, :require_authenticated_user]

    live_session :require_authenticated_user,
      on_mount: [
        {QuienEsMiAmigoInvisibleWeb.Locale, :set_locale},
        {QuienEsMiAmigoInvisibleWeb.UserAuth, :require_authenticated},
        # Contador de chats sin leer y toast de mensaje nuevo en cualquier pantalla.
        QuienEsMiAmigoInvisibleWeb.InboxNotifier
      ] do
      live "/users/settings", UserLive.Settings, :edit
      live "/users/settings/confirm-email/:token", UserLive.Settings, :confirm_email
      live "/users/profile", UserLive.Settings, :edit

      # Grupos y chat (SPEC 12): toda la autorización fina por membresía
      # vive en el contexto; aquí solo exigimos sesión iniciada.
      live "/dashboard", DashboardLive, :index
      live "/groups/new", GroupLive.New, :new
      live "/groups/:id", GroupLive.Show, :show
      live "/groups/:id/edit", GroupLive.Edit, :edit
      live "/chats", ChatsLive, :index
      live "/conversations/:id", ConversationLive, :show
    end

    post "/users/update-password", UserSessionController, :update_password
  end

  scope "/", QuienEsMiAmigoInvisibleWeb do
    pipe_through [:browser]

    # La IP del cliente viaja firmada en la sesión de las LiveViews para
    # el límite de creación del sorteo rápido (ver ClientIp).
    live_session :current_user,
      session: {QuienEsMiAmigoInvisibleWeb.ClientIp, :session, []},
      on_mount: [
        {QuienEsMiAmigoInvisibleWeb.Locale, :set_locale},
        {QuienEsMiAmigoInvisibleWeb.UserAuth, :mount_current_scope},
        # Con sesión (p. ej. reautenticación) también hay avisos de chat, y
        # Layouts.app pinta el hook de visibilidad que necesita este handler.
        QuienEsMiAmigoInvisibleWeb.InboxNotifier
      ] do
      live "/users/register", UserLive.Registration, :new
      live "/users/log-in", UserLive.Login, :new
      live "/users/confirm", UserLive.ConfirmationInstructions, :new
      live "/users/reset-password", UserLive.ForgotPassword, :new
      live "/users/reset-password/:token", UserLive.ResetPassword, :edit

      # Sorteo rápido: sin cuenta ni emails (con o sin sesión). Una ruta
      # de creación por idioma (ambas valen en los dos dominios) y la
      # página pública del sorteo.
      live "/sorteo-rapido", QuickDrawLive.New, :new
      live "/quick-draw", QuickDrawLive.New, :new
      live "/s/:slug", QuickDrawLive.Show, :show
    end

    post "/users/log-in", UserSessionController, :create
    delete "/users/log-out", UserSessionController, :delete
    get "/users/confirm/:token", UserConfirmationController, :confirm

    # Google OAuth (email verificado, vinculación por email normalizado)
    get "/auth/google", GoogleAuthController, :request
    get "/auth/google/callback", GoogleAuthController, :callback
  end
end
