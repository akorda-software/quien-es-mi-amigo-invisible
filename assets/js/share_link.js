// Enlace para compartir (invitación de grupo, sorteo rápido): copiar al
// portapapeles y, en móviles, el menú nativo de compartir.
//
// Botones dentro del elemento del hook:
//   [data-share-copy]     copia el enlace.
//   [data-share-native]   abre el menú nativo (oculto si no existe).
//   [data-share-primary]  menú nativo (ahí ya se puede copiar); solo
//                         donde no existe, copia.
// En cada botón, [data-share-copy-label] dice «¡Copiado!» un momento.
const ShareLink = {
  mounted() {
    this.el.addEventListener("click", e => {
      const copy = e.target.closest("[data-share-copy]")
      const primary = e.target.closest("[data-share-primary]")
      if(copy){ this.copy(copy) }
      if(e.target.closest("[data-share-native]")){ this.share() }
      if(primary){ navigator.share ? this.share() : this.copy(primary) }
    })
    // Tocar el campo selecciona el enlace entero.
    this.el.querySelector("[data-share-url]")?.addEventListener("focus", e => e.target.select())
    this.setup()
  },
  updated() { this.setup() },
  destroyed() { clearTimeout(this.timer) },
  setup() {
    const native = this.el.querySelector("[data-share-native]")
    if(native && navigator.share){ native.hidden = false }
  },
  async copy(button) {
    const url = this.el.dataset.url
    try {
      await navigator.clipboard.writeText(url)
    } catch(_e) {
      // Sin permiso de portapapeles: se selecciona para copiar a mano.
      const input = this.el.querySelector("[data-share-url]")
      if(input){ input.focus(); input.select() }
      return
    }
    const label = button?.querySelector("[data-share-copy-label]")
    if(!label){ return }
    if(this.copiedLabel && this.copiedLabel !== label){ this.restore() }
    this.copiedLabel = label
    this.original = this.original || label.textContent
    label.textContent = this.el.dataset.copied
    this.el.classList.add("is-copied")
    clearTimeout(this.timer)
    this.timer = setTimeout(() => this.restore(), 1800)
  },
  restore() {
    if(this.copiedLabel && this.original){ this.copiedLabel.textContent = this.original }
    this.copiedLabel = null
    this.original = null
    this.el.classList.remove("is-copied")
  },
  share() {
    const {title, text, url} = this.el.dataset
    navigator.share({title, text, url}).catch(() => {})
  },
}

export default ShareLink
