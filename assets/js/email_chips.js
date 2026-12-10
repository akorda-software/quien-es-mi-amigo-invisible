// Campo de emails con "chips" para invitar (GroupLive: #invite-emails).
//
// - Al escribir un email y pulsar Enter, coma, punto y coma, espacio o Tab
//   (o al salir del campo) se convierte en chip, solo si tiene formato de
//   email; si no, el texto se queda marcado para corregirlo.
// - Pegar una lista crea todos los chips válidos de golpe; lo inválido se
//   queda en el campo.
// - Borrar con el campo vacío: el primer Retroceso marca el último chip y
//   el segundo lo quita. Cada chip tiene su ✕.
// - Sugerencias con los emails que tú has invitado antes (data-contacts),
//   con flechas + Enter o tocando.
// - Lo que se envía es el campo oculto invite[emails]: los chips y, si es
//   válido, lo que quede escrito.
// - El servidor avisa con "invite:sent" para vaciarlo tras invitar.
const EMAIL = /^[^@,;\s]+@[^@,;\s]+\.[^@,;\s]+$/
const SEPARATOR = /[,;\s]+/
const MAX_SUGGESTIONS = 6

const normalize = text => text.trim().toLowerCase()

const EmailChips = {
  mounted() {
    this.emails = []
    this.active = -1
    this.contacts = JSON.parse(this.el.dataset.contacts || "[]")
    this.input = this.el.querySelector("[data-chips-input]")
    this.list = this.el.querySelector("[data-chips-list]")
    this.menu = this.el.querySelector("[data-chips-menu]")
    this.value = this.el.querySelector("[data-chips-value]")
    this.hint = this.el.querySelector("[data-chips-hint]")
    this.defaultHint = this.hint.textContent

    this.input.addEventListener("input", () => this.onInput())
    this.input.addEventListener("keydown", e => this.onKeydown(e))
    this.input.addEventListener("paste", e => this.onPaste(e))
    this.input.addEventListener("focus", () => this.suggest())
    this.input.addEventListener("blur", () => {
      // Tocar una sugerencia no debe perder el foco antes del clic.
      this.blurTimer = setTimeout(() => { this.commit(this.input.value, {quiet: true}); this.closeMenu() }, 120)
    })
    this.el.querySelector("[data-chips-field]").addEventListener("click", e => {
      if(e.target.closest("[data-chips-remove]")){ return }
      this.input.focus()
    })
    this.list.addEventListener("click", e => {
      const button = e.target.closest("[data-chips-remove]")
      if(button){ this.remove(button.dataset.chipsRemove); this.input.focus() }
    })
    this.menu.addEventListener("mousedown", e => e.preventDefault())
    this.menu.addEventListener("click", e => {
      const option = e.target.closest("[data-email]")
      if(option){ this.pick(option.dataset.email) }
    })
    this.handleEvent("invite:sent", () => this.clear())
  },

  updated() {
    // LiveView reescribe los data-* del contenedor ignorado: las
    // sugerencias cambian tras invitar (los ya invitados salen de la lista).
    this.contacts = JSON.parse(this.el.dataset.contacts || "[]")
  },

  destroyed() { clearTimeout(this.blurTimer) },

  onInput() {
    this.setInvalid(false)
    const parts = this.input.value.split(SEPARATOR)
    if(parts.length > 1){
      // Móviles (Android) no siempre dan la tecla en keydown: el separador
      // llega aquí. Todo menos el último trozo está terminado.
      const rest = parts.pop()
      const bad = parts.filter(part => !this.commit(part, {quiet: true}))
      this.input.value = [...bad, rest].filter(Boolean).join(" ")
      if(bad.length){ this.setInvalid(true) }
    }
    this.sync()
    this.suggest()
  },

  onKeydown(e) {
    const text = this.input.value
    const open = !this.menu.hidden && this.options().length > 0

    if(open && (e.key === "ArrowDown" || e.key === "ArrowUp")){
      e.preventDefault()
      const count = this.options().length
      this.active = (this.active + (e.key === "ArrowDown" ? 1 : -1) + count) % count
      return this.highlight()
    }
    if(e.key === "Escape" && open){ e.preventDefault(); return this.closeMenu() }

    if(e.key === "Enter"){
      if(open && this.active >= 0){ e.preventDefault(); return this.pick(this.options()[this.active].dataset.email) }
      // Con texto, Enter crea el chip; con el campo vacío envía el formulario.
      if(text.trim() !== ""){ e.preventDefault(); this.commit(text) }
      return
    }
    if([",", ";", " "].includes(e.key) || (e.key === "Tab" && text.trim() !== "")){
      if(text.trim() === ""){ if(e.key !== "Tab"){ e.preventDefault() } return }
      if(this.commit(text) || e.key !== "Tab"){ e.preventDefault() }
      return
    }
    if(e.key === "Backspace" && text === "" && this.emails.length){
      const last = this.list.lastElementChild
      if(last && last.classList.contains("is-marked")){ this.remove(this.emails.at(-1)) }
      else if(last){ last.classList.add("is-marked") }
      return
    }
    this.list.lastElementChild?.classList.remove("is-marked")
  },

  onPaste(e) {
    const pasted = e.clipboardData?.getData("text")
    if(!pasted || !SEPARATOR.test(pasted.trim())){ return }
    e.preventDefault()
    const bad = (this.input.value + " " + pasted).split(SEPARATOR).filter(Boolean)
      .filter(part => !this.commit(part, {quiet: true}))
    this.input.value = bad.join(" ")
    this.setInvalid(bad.length > 0)
    this.sync()
  },

  // Crea el chip si el texto es un email válido. Devuelve si se aceptó
  // (un texto vacío o repetido cuenta como aceptado: no hay nada que corregir).
  commit(text, {quiet = false} = {}) {
    const email = normalize(text)
    if(email === ""){ return true }
    if(!EMAIL.test(email)){
      if(!quiet){ this.setInvalid(true) }
      else if(normalize(this.input.value) === email){ this.setInvalid(true) }
      return false
    }
    if(!this.emails.includes(email)){
      this.emails.push(email)
      this.render()
    }
    if(normalize(this.input.value) === email){ this.input.value = "" }
    this.setInvalid(false)
    this.sync()
    this.suggest()
    return true
  },

  pick(email) {
    this.input.value = ""
    this.commit(email)
    this.closeMenu()
    this.input.focus()
  },

  remove(email) {
    this.emails = this.emails.filter(e => e !== email)
    this.render()
    this.sync()
  },

  clear() {
    this.emails = []
    this.input.value = ""
    this.setInvalid(false)
    this.render()
    this.sync()
  },

  render() {
    const label = this.el.dataset.removeLabel || "×"
    this.list.replaceChildren(...this.emails.map(email => {
      const chip = document.createElement("li")
      chip.className = "chip"
      const text = document.createElement("span")
      text.className = "chip__text"
      text.textContent = email
      const remove = document.createElement("button")
      remove.type = "button"
      remove.className = "chip__remove"
      remove.dataset.chipsRemove = email
      remove.setAttribute("aria-label", `${label} ${email}`)
      remove.textContent = "×"
      chip.append(text, remove)
      return chip
    }))
    this.input.placeholder = this.emails.length ? "" : (this.el.dataset.placeholder || "")
  },

  // Campo oculto que se envía: chips + lo escrito si ya es un email válido.
  sync() {
    const pending = normalize(this.input.value)
    const all = EMAIL.test(pending) && !this.emails.includes(pending) ? [...this.emails, pending] : this.emails
    this.value.value = all.join("\n")
  },

  setInvalid(invalid) {
    this.el.classList.toggle("is-invalid", invalid)
    this.input.setAttribute("aria-invalid", invalid ? "true" : "false")
    this.hint.textContent = invalid ? this.el.dataset.invalid : this.defaultHint
  },

  // ---- Sugerencias ------------------------------------------------------

  options() { return [...this.menu.querySelectorAll("[data-email]")] },

  suggest() {
    const query = normalize(this.input.value)
    if(query.length < 1 || !this.contacts.length){ return this.closeMenu() }
    const available = this.contacts.filter(email => !this.emails.includes(email) && email.includes(query))
    const matches = [
      ...available.filter(email => email.startsWith(query)),
      ...available.filter(email => !email.startsWith(query)),
    ].slice(0, MAX_SUGGESTIONS)
    if(!matches.length || (matches.length === 1 && matches[0] === query)){ return this.closeMenu() }

    this.menu.replaceChildren(...matches.map((email, index) => {
      const option = document.createElement("li")
      option.id = `${this.menu.id}-${index}`
      option.className = "chips__option"
      option.setAttribute("role", "option")
      option.dataset.email = email
      const at = email.indexOf(query)
      const strong = document.createElement("strong")
      strong.textContent = email.slice(at, at + query.length)
      option.append(email.slice(0, at), strong, email.slice(at + query.length))
      return option
    }))
    this.active = -1
    this.menu.hidden = false
    this.input.setAttribute("aria-expanded", "true")
    this.highlight()
  },

  highlight() {
    this.options().forEach((option, index) => {
      const on = index === this.active
      option.classList.toggle("is-active", on)
      option.setAttribute("aria-selected", on ? "true" : "false")
      if(on){ option.scrollIntoView({block: "nearest"}) }
    })
    const current = this.options()[this.active]
    if(current){ this.input.setAttribute("aria-activedescendant", current.id) }
    else{ this.input.removeAttribute("aria-activedescendant") }
  },

  closeMenu() {
    this.menu.hidden = true
    this.active = -1
    this.input.setAttribute("aria-expanded", "false")
    this.input.removeAttribute("aria-activedescendant")
  },
}

export default EmailChips
