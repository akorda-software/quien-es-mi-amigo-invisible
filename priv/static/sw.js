// Service worker de la app: avisos del navegador (Web Push) y cargas de
// página resistentes a cortes de red.
//
// Push: el servidor ya evita enviar push si tienes la app abierta (ahí sale
// el toast), así que aquí siempre se muestra la notificación: los
// navegadores exigen que cada push visible acabe en una notificación.
//
// Navegaciones: al volver de segundo plano en el móvil el navegador recarga
// la página (la descartó, o LiveView recarga tras un despliegue) y la red
// suele tardar un par de segundos en volver. Sin esto se ve la página de
// error del navegador. No se cachea nada: solo se reintenta y, si no hay
// manera, se sirve una página propia que vuelve a intentarlo sola.

self.addEventListener("install", () => self.skipWaiting())
self.addEventListener("activate", event => event.waitUntil(self.clients.claim()))

// Esperas entre reintentos (~4 s en total antes de rendirse).
const RETRY_DELAYS = [500, 1200, 2400]
// El proxy responde esto mientras la app arranca en un despliegue.
const GATEWAY_ERRORS = new Set([502, 503, 504])

const sleep = ms => new Promise(resolve => setTimeout(resolve, ms))

self.addEventListener("fetch", event => {
  const request = event.request
  // Solo cargas de página GET: los POST (formularios, login) no se repiten.
  if(request.mode !== "navigate" || request.method !== "GET"){ return }
  event.respondWith(navigate(request))
})

async function navigate(request) {
  for(let attempt = 0; ; attempt++){
    const last = attempt >= RETRY_DELAYS.length
    try {
      const response = await fetch(request)
      if(!GATEWAY_ERRORS.has(response.status)){ return response }
      if(last){ return offlinePage() }
    } catch (_e) {
      if(last){ return offlinePage() }
    }
    await sleep(RETRY_DELAYS[attempt])
  }
}

const OFFLINE_TEXT = {
  es: {
    title: "Sin conexión",
    headline: "Se ha cortado la conexión",
    body: "No hemos podido cargar la página. Lo reintentamos solos en cuanto vuelva la red.",
    retry: "Reintentar ahora",
  },
  en: {
    title: "Offline",
    headline: "Connection lost",
    body: "We couldn't load the page. We'll try again on our own as soon as you're back online.",
    retry: "Try again now",
  },
}

// Mismo idioma que el dominio de entrada (secretsanta.* es el inglés).
function offlinePage() {
  const lang = /secretsanta/i.test(self.location.hostname) ? "en" : "es"
  const t = OFFLINE_TEXT[lang]

  // Sin JS: el meta refresh recarga la misma URL, que vuelve a pasar por
  // aquí; en cuanto hay red se carga la página de verdad.
  const html = `<!DOCTYPE html>
<html lang="${lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="theme-color" content="#131210">
<meta http-equiv="refresh" content="5">
<title>${t.title}</title>
<style>
  :root { color-scheme: dark; }
  * { box-sizing: border-box; }
  body {
    margin: 0; min-height: 100vh; min-height: 100dvh;
    display: grid; place-items: center; padding: 24px;
    background: #131210; color: #f4efe6;
    font: 17px/1.5 "Segoe UI", Helvetica, Arial, sans-serif;
  }
  main {
    width: 100%; max-width: 380px; padding: 28px 24px;
    background: #ffd23f; color: #131210; border: 3px solid #131210;
    border-radius: 18px; box-shadow: 6px 6px 0 #f4efe6;
    animation: rise .4s ease-out both;
  }
  .dot {
    width: 12px; height: 12px; border-radius: 50%; background: #131210;
    margin-bottom: 16px; animation: pulse 1.4s ease-in-out infinite;
  }
  h1 {
    margin: 0 0 8px; font: 900 26px/1.1 "Arial Black", Arial, Helvetica, sans-serif;
    text-transform: uppercase; letter-spacing: -.01em;
  }
  p { margin: 0 0 22px; }
  a {
    display: inline-block; padding: 12px 18px; border-radius: 12px;
    background: #131210; color: #ffd23f; font-weight: 700; text-decoration: none;
    transition: transform .15s ease;
  }
  a:active { transform: scale(.97); }
  @keyframes pulse { 50% { opacity: .25; transform: scale(.8); } }
  @keyframes rise { from { opacity: 0; transform: translateY(8px); } }
  @media (prefers-reduced-motion: reduce) { main, .dot { animation: none; } }
</style>
</head>
<body>
<main>
  <div class="dot" aria-hidden="true"></div>
  <h1>${t.headline}</h1>
  <p>${t.body}</p>
  <a href="">${t.retry}</a>
</main>
</body>
</html>`

  return new Response(html, {
    status: 503,
    headers: {"Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store"},
  })
}

self.addEventListener("push", event => {
  let data = {}
  try { data = event.data ? event.data.json() : {} } catch (_e) { data = {} }

  const title = data.title || "💬"
  event.waitUntil(self.registration.showNotification(title, {
    body: data.body || "",
    // Un aviso por chat: los mensajes siguientes lo sustituyen, no apilan.
    tag: data.tag || "chat",
    // Varios mensajes seguidos: el servidor manda los siguientes en silencio
    // (solo actualizan el texto); suena el primero y, como mucho, uno por minuto.
    renotify: data.silent !== true,
    silent: data.silent === true,
    icon: "/images/icon-192.png",
    data: {url: data.url || "/chats"},
  }))
})

self.addEventListener("notificationclick", event => {
  event.notification.close()
  const target = new URL(event.notification.data?.url || "/chats", self.location.origin)

  event.waitUntil((async () => {
    const windows = await self.clients.matchAll({type: "window", includeUncontrolled: true})
    // Si ya hay una pestaña de la app en ese dominio, se reutiliza.
    const same = windows.find(client => new URL(client.url).origin === target.origin)
    if(same){
      try {
        await same.focus()
        return await same.navigate(target.href)
      } catch (_e) {
        // Pestaña no controlada por este worker: abrimos una nueva.
      }
    }
    return self.clients.openWindow(target.href)
  })())
})
