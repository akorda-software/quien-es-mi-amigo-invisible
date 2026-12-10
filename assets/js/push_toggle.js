// Activa/desactiva las notificaciones del navegador en ESTE navegador.
// Estados (data-state): loading, off, on, busy, denied, unsupported,
// ios (iPhone sin la web añadida a la pantalla de inicio), error.
const PushToggle = {
  mounted() {
    this.card = this.el.querySelector("[data-push-card]")
    this.button = this.el.querySelector("[data-push-action]")
    this.note = this.el.querySelector("[data-push-note]")
    this.button.addEventListener("click", () => this.toggle())
    this.el.querySelector("[data-push-test]").addEventListener("click", () => this.test())
    // Al volver a la pestaña (p. ej. Chrome del móvil tras minimizar)
    // o al reconectar, se vuelve a leer la suscripción real.
    this.onVisible = () => { if(document.visibilityState === "visible"){ this.refresh() } }
    document.addEventListener("visibilitychange", this.onVisible)
    this.refresh()
  },
  reconnected() { this.refresh() },
  destroyed() {
    this.gone = true
    document.removeEventListener("visibilitychange", this.onVisible)
  },
  state() { return this.card.dataset.state },
  // pushEvent rechaza si la LiveView no está conectada (p. ej. el móvil
  // vuelve y aún reconecta): resuelve a null y reconnected() lo repite.
  send(event, payload) {
    return this.pushEvent(event, payload).catch(() => null)
  },
  set(state) {
    // Las comprobaciones son asíncronas: la vista pudo desmontarse entre medias.
    if(this.gone){ return }
    this.card.dataset.state = state
    this.button.disabled = state === "busy" || state === "loading"
    if(state !== "on"){ this.say(null) }
  },
  say(kind) {
    if(this.gone){ return }
    this.note.hidden = !kind
    this.note.textContent = kind ? this.note.dataset[kind] : ""
    this.note.classList.toggle("push-card__note--error", kind === "failed")
  },
  supported() {
    return "serviceWorker" in navigator && "PushManager" in window && "Notification" in window
  },
  ios() {
    const ua = navigator.userAgent
    const apple = /iphone|ipad|ipod/i.test(ua) || (navigator.platform === "MacIntel" && navigator.maxTouchPoints > 1)
    const installed = window.matchMedia("(display-mode: standalone)").matches || navigator.standalone === true
    return apple && !installed
  },
  async subscription() {
    const reg = await navigator.serviceWorker.getRegistration("/")
    return reg ? reg.pushManager.getSubscription() : null
  },
  async refresh() {
    if(this.state() === "busy"){ return }
    if(!this.supported()){ return this.set(this.ios() ? "ios" : "unsupported") }
    if(Notification.permission === "denied"){ return this.set("denied") }
    try {
      let sub = await this.subscription()
      if(!sub){ return this.set("off") }
      // Creada con otras claves del servidor: los envíos fallarían sin
      // que se note. Se rehace en silencio (el permiso ya está dado).
      if(!this.sameKey(sub)){
        await sub.unsubscribe()
        if(Notification.permission !== "granted"){ return this.set("off") }
        sub = await this.subscribe()
      }
      // Re-sincroniza: el servidor pudo borrarla o cambiar de cuenta.
      this.send("push:subscribe", sub.toJSON()).then(reply => reply && this.set(reply.ok ? "on" : "error"))
    } catch(_e) { this.set("off") }
  },
  sameKey(sub) {
    const key = sub.options && sub.options.applicationServerKey
    if(!key){ return true }
    const current = this.keyBytes(this.el.dataset.vapidKey)
    const bytes = new Uint8Array(key)
    return bytes.length === current.length && bytes.every((b, i) => b === current[i])
  },
  async subscribe() {
    const reg = await navigator.serviceWorker.register("/sw.js", {scope: "/"})
    await navigator.serviceWorker.ready
    return reg.pushManager.subscribe({
      userVisibleOnly: true,
      applicationServerKey: this.keyBytes(this.el.dataset.vapidKey),
    })
  },
  async test() {
    const sub = await this.subscription()
    if(!sub){ return this.set("off") }
    this.say("sending")
    this.send("push:test", {endpoint: sub.endpoint}).then(reply => this.say(reply?.ok ? "sent" : "failed"))
  },
  async toggle() {
    const was = this.state()
    this.set("busy")
    try {
      if(was === "on"){
        const sub = await this.subscription()
        if(sub){
          this.send("push:unsubscribe", {endpoint: sub.endpoint})
          await sub.unsubscribe()
        }
        return this.set("off")
      }
      const permission = await Notification.requestPermission()
      if(permission !== "granted"){ return this.set(permission === "denied" ? "denied" : "off") }
      const sub = await this.subscribe()
      this.send("push:subscribe", sub.toJSON()).then(reply => this.set(reply?.ok ? "on" : "error"))
    } catch(_e) {
      this.set(Notification.permission === "denied" ? "denied" : "error")
    }
  },
  keyBytes(key) {
    const b64 = key.replace(/-/g, "+").replace(/_/g, "/")
    const raw = atob(b64 + "=".repeat((4 - b64.length % 4) % 4))
    return Uint8Array.from(raw, c => c.charCodeAt(0))
  },
}

export default PushToggle
