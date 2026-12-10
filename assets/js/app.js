// If you want to use Phoenix channels, run `mix help phx.gen.channel`
// to get started and then uncomment the line below.
// import "./user_socket.js"

// You can include dependencies in two ways.
//
// The simplest option is to put them in assets/vendor and
// import them using relative paths:
//
//     import "../vendor/some-package.js"
//
// Alternatively, you can `npm install some-package --prefix assets` and import
// them using a path starting with the package name:
//
//     import "some-package"
//
// If you have dependencies that try to import CSS, esbuild will generate a separate `app.css` file.
// To load it, simply add a second `<link>` to your `root.html.heex` file.

// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
// Establish Phoenix Socket and LiveView configuration.
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import {hooks as colocatedHooks} from "phoenix-colocated/quien_es_mi_amigo_invisible"
import topbar from "../vendor/topbar"
import {initScratch, shuffleText} from "./scratch"
import {initRing} from "./ring"
import PushToggle from "./push_toggle"
import EmailChips from "./email_chips"
import ShareLink from "./share_link"
import InviteImage from "./invite_image"

const csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")

const ResetForm = {
  mounted() {
    this.handleEvent("reset-form", ({form}) => {
      if(this.el.id === form){ this.el.reset() }
    })
  }
}

// Toasts que se cierran solos (el de mensaje nuevo): ejecuta el JS de
// data-dismiss pasado el tiempo; si el puntero está encima, espera.
const AutoDismiss = {
  mounted(){ this.arm() },
  updated(){ this.arm() },
  destroyed(){ clearTimeout(this.timer) },
  arm(){
    clearTimeout(this.timer)
    const ms = parseInt(this.el.dataset.dismissAfter || "8000", 10)
    this.timer = setTimeout(() => {
      if(this.el.matches(":hover")){ return this.arm() }
      this.liveSocket.execJS(this.el, this.el.dataset.dismiss)
    }, ms)
  }
}

// Horas en la zona horaria del navegador (el servidor solo sabe UTC):
// <GC.local_time>. "auto": hoy la hora; otro día la fecha corta.
const LocalTime = {
  mounted(){ this.render() },
  updated(){ this.render() },
  render(){
    const at = new Date(this.el.getAttribute("datetime"))
    if(isNaN(at)){ return }
    const lang = document.documentElement.lang || undefined
    const today = at.toDateString() === new Date().toDateString()
    const options = this.el.dataset.format === "auto" && !today
      ? {day: "numeric", month: "short", year: at.getFullYear() === new Date().getFullYear() ? undefined : "numeric"}
      : {hour: "2-digit", minute: "2-digit"}
    this.el.textContent = new Intl.DateTimeFormat(lang, options).format(at)
  }
}

// Estado de la pestaña → servidor (InboxNotifier): no se envía push
// mientras la app se está mirando (visible y con el foco). Se repite cada
// pocos segundos: si el móvil congela la página o se pierde el aviso de
// "segundo plano", la presencia caduca sola y los avisos vuelven a salir.
const PRESENCE_HEARTBEAT_MS = 15000
const InboxVisibility = {
  mounted(){
    this.state = () => {
      const visible = document.visibilityState === "visible"
      return {visible, focused: visible && document.hasFocus()}
    }
    // Sin conexión (aún uniéndose o reconectando) pushEvent rechaza: se omite;
    // el servidor da la pantalla por mirada al montar y el latido corrige.
    const push = state => { this.pushEvent("inbox:visibility", state).catch(() => {}) }
    this.report = () => push(this.state())
    this.hidden = () => push({visible: false, focused: false})
    this.beat = () => { if(document.visibilityState === "visible"){ this.report() } }
    document.addEventListener("visibilitychange", this.report)
    window.addEventListener("focus", this.report)
    window.addEventListener("blur", this.report)
    window.addEventListener("pagehide", this.hidden)
    this.timer = setInterval(this.beat, PRESENCE_HEARTBEAT_MS)
    this.report()
  },
  reconnected(){ this.report() },
  destroyed(){
    clearInterval(this.timer)
    document.removeEventListener("visibilitychange", this.report)
    window.removeEventListener("focus", this.report)
    window.removeEventListener("blur", this.report)
    window.removeEventListener("pagehide", this.hidden)
  },
}

const liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  params: {_csrf_token: csrfToken},
  hooks: {ResetForm, AutoDismiss, InboxVisibility, LocalTime, PushToggle, EmailChips, ShareLink, InviteImage, ...colocatedHooks},
})

const themeColor = (name, alpha) => {
  const value = getComputedStyle(document.documentElement).getPropertyValue(name).trim()
  if(alpha && /^#[0-9a-fA-F]{6}$/.test(value)){ return value + alpha }
  return value
}

// Show progress bar on live navigation and form submits
topbar.config({
  barColors: {0: themeColor("--color-clay-deep")},
  shadowColor: themeColor("--color-ink", "40"),
})
window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

document.documentElement.classList.add("js")
const reducedMotion = () => window.matchMedia("(prefers-reduced-motion: reduce)").matches

// Chats sin leer: el contador de la cabecera vive en el layout raíz (no lo
// repinta LiveView), así que lo actualiza el evento inbox:unread. El título
// de la pestaña lleva "(n)" para enterarse aunque esté en segundo plano.
const unreadPrefix = /^\(\d+\+?\) /
window.addEventListener("phx:inbox:unread", ({detail}) => {
  const count = Number(detail.count) || 0
  const label = count > 99 ? "99+" : String(count)
  document.querySelectorAll("[data-inbox-badge]").forEach(badge => {
    const bumped = count > 0 && badge.textContent.trim() !== label
    badge.textContent = count > 0 ? label : ""
    badge.hidden = count === 0
    if(bumped && !reducedMotion()){
      badge.classList.remove("is-bumped")
      void badge.offsetWidth
      badge.classList.add("is-bumped")
    }
  })
  const title = document.title.replace(unreadPrefix, "")
  document.title = count > 0 ? `(${label}) ${title}` : title
})

// Cerrar sesión: este navegador deja de recibir avisos de esa cuenta.
// Se anula la suscripción push antes de seguir con el logout (el servidor
// borra la fila en el siguiente envío, al recibir 410). Máximo 2 s.
window.addEventListener("click", e => {
  const link = e.target.closest("#nav-logout")
  if(!link || link.dataset.pushCleared || !("serviceWorker" in navigator)){ return }
  e.preventDefault()
  e.stopImmediatePropagation()
  const cleanup = navigator.serviceWorker.getRegistration("/")
    .then(reg => reg && reg.pushManager.getSubscription())
    .then(sub => sub && sub.unsubscribe())
    .catch(() => null)
  const timeout = new Promise(resolve => setTimeout(resolve, 2000))
  Promise.race([cleanup, timeout]).then(() => {
    link.dataset.pushCleared = "true"
    link.click()
  })
}, true)

// Selector de idioma: el layout raíz no se repinta en navegaciones
// LiveView, así que la ruta de destino se toma de la URL actual al pulsar.
document.addEventListener("click", e => {
  const link = e.target.closest("a[data-locale-switch]")
  if(!link){ return }
  const url = new URL(link.href, window.location.href)
  url.searchParams.set("redirect", window.location.pathname + window.location.search)
  link.href = url.toString()
}, true)

// Menú de usuario (<details>): se cierra al pulsar fuera, al elegir una
// opción (la cabecera no se repinta al navegar entre pantallas LiveView)
// o con Escape.
document.addEventListener("click", e => {
  document.querySelectorAll("details.user-menu[open]").forEach(menu => {
    if(!menu.contains(e.target) || e.target.closest(".user-menu__panel a")){ menu.removeAttribute("open") }
  })
})
document.addEventListener("keydown", e => {
  if(e.key !== "Escape"){ return }
  document.querySelectorAll("details.user-menu[open]").forEach(menu => {
    menu.removeAttribute("open")
    menu.querySelector("summary")?.focus()
  })
})

const initLanding = () => {
  // Cabecera de la landing: amarilla (parte del cartel) arriba del todo;
  // en cuanto bajas pasa a la barra de tinta fija del resto de la app.
  const header = document.querySelector("#site-header")
  if(header && document.querySelector("#landing")){
    let ticking = false
    const update = () => {
      header.classList.toggle("is-scrolled", window.scrollY > 12)
      ticking = false
    }
    window.addEventListener("scroll", () => {
      if(!ticking){ ticking = true; requestAnimationFrame(update) }
    }, {passive: true})
    update()
  }

  // Landing: el nombre tapado "se sortea" entre los demás y cae en ••••.
  const chip = document.querySelector("[data-shuffle]")
  const chipNames = chip ? chip.dataset.shuffle.split(",") : []
  if(chip){
    setTimeout(() => shuffleText(chip, chipNames, 1500), 900)
    chip.addEventListener("pointerenter", () => shuffleText(chip, chipNames, 900))
  }

  const ticket = document.querySelector("[data-scratch]")
  if(ticket){
    initScratch(ticket, {onReveal: () => chip && shuffleText(chip, chipNames, 700)})
  }

  const ring = document.querySelector("[data-ring]")
  const ringControls = document.querySelector("[data-ring-controls]")
  if(ring && ringControls){ initRing(ring, ringControls) }

  // Bloques que se activan una vez al entrar en pantalla (.is-in).
  // La demo del chat además solo anima los puntitos mientras se ve.
  const revealables = document.querySelectorAll("[data-reveal], .letter-demo")
  if("IntersectionObserver" in window){
    const io = new IntersectionObserver(entries => {
      entries.forEach(entry => {
        const el = entry.target
        if(entry.isIntersecting){ el.classList.add("is-in") }
        el.classList.toggle("is-live", entry.isIntersecting)
      })
    }, {threshold: 0.35})
    revealables.forEach(el => io.observe(el))
  } else {
    revealables.forEach(el => el.classList.add("is-in"))
  }
}
if(document.readyState === "loading"){
  document.addEventListener("DOMContentLoaded", initLanding)
} else {
  initLanding()
}

// Sorteo hecho: papelillos de verbena en los colores del cartel.
const celebrate = () => {
  if(reducedMotion()){ return }
  const canvas = document.createElement("canvas")
  canvas.className = "confetti-canvas"
  canvas.setAttribute("aria-hidden", "true")
  document.body.appendChild(canvas)
  const ctx = canvas.getContext("2d")
  const dpr = Math.min(window.devicePixelRatio || 1, 2)
  const w = window.innerWidth
  const h = window.innerHeight
  canvas.width = w * dpr
  canvas.height = h * dpr
  ctx.scale(dpr, dpr)

  const colors = ["#ffd23f", "#18bcef", "#e10f4a", "#f4efe6"]
  const count = Math.min(170, Math.round(w / 7))
  const pieces = Array.from({length: count}, (_, i) => {
    const fromLeft = i % 2 === 0
    return {
      x: fromLeft ? -10 : w + 10,
      y: h * (0.35 + Math.random() * 0.3),
      vx: (fromLeft ? 1 : -1) * (4 + Math.random() * 9),
      vy: -(9 + Math.random() * 10),
      w: 6 + Math.random() * 7,
      h: 9 + Math.random() * 9,
      rot: Math.random() * Math.PI,
      vr: (Math.random() - 0.5) * 0.35,
      flip: Math.random() * Math.PI,
      vf: 0.08 + Math.random() * 0.12,
      color: colors[i % colors.length],
    }
  })

  const start = performance.now()
  const frame = now => {
    const elapsed = now - start
    ctx.clearRect(0, 0, w, h)
    let alive = 0
    for(const p of pieces){
      p.vy += 0.32
      p.vx *= 0.985
      p.vy = Math.min(p.vy, 5.5)
      p.x += p.vx + Math.sin(p.flip) * 0.6
      p.y += p.vy
      p.rot += p.vr
      p.flip += p.vf
      if(p.y < h + 30){ alive++ }
      ctx.save()
      ctx.translate(p.x, p.y)
      ctx.rotate(p.rot)
      ctx.scale(1, Math.cos(p.flip))
      ctx.globalAlpha = Math.max(0, Math.min(1, (4200 - elapsed) / 600))
      ctx.fillStyle = p.color
      ctx.fillRect(-p.w / 2, -p.h / 2, p.w, p.h)
      ctx.restore()
    }
    if(alive > 0 && elapsed < 4200){
      requestAnimationFrame(frame)
    } else {
      canvas.remove()
    }
  }
  requestAnimationFrame(frame)
}
window.addEventListener("phx:celebrate", celebrate)

// Service worker para todos (no solo con avisos activados): al volver de
// segundo plano sin red aún, reintenta la carga y, si no, muestra una
// página propia en vez del error del navegador. Ver priv/static/sw.js.
if("serviceWorker" in navigator){
  window.addEventListener("load", () => {
    navigator.serviceWorker.register("/sw.js", {scope: "/"}).catch(() => null)
  })
}

// connect if there are any LiveViews on the page
liveSocket.connect()

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = liveSocket

// The lines below enable quality of life phoenix_live_reload
// development features:
//
//     1. stream server logs to the browser console
//     2. click on elements to jump to their definitions in your code editor
//
if (process.env.NODE_ENV === "development") {
  window.addEventListener("phx:live_reload:attached", ({detail: reloader}) => {
    let keyDown
    window.addEventListener("keydown", e => keyDown = e.key)
    window.addEventListener("keyup", _e => keyDown = null)
    window.addEventListener("click", e => {
      if(keyDown === "c"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtCaller(e.target)
      } else if(keyDown === "d"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtDef(e.target)
      }
    }, true)

    window.liveReloader = reloader
  })
}

