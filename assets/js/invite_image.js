// Imagen de vista previa del enlace de invitación (GroupLive,
// #invite-link-image). El servidor no puede dibujar texto, así que se
// dibuja aquí (canvas 1200×630, estilo de la web) con los textos que manda
// el servidor ya traducidos (data-texts) y se sube (invite-link:image).
// Solo si la imagen guardada no corresponde a lo que hay que enseñar
// (data-key ≠ data-stored-key): p. ej. al crear el enlace o si cambian el
// nombre, la fecha o el presupuesto.
const W = 1200, H = 630
const YELLOW = "#ffd23f", INK = "#131210", PAPER = "#f4efe6"
const DISPLAY = '"Archivo Black", "Arial Black", sans-serif'
const TEXT = '"Source Sans 3", "Segoe UI", sans-serif'

const loadImage = src => new Promise((resolve, reject) => {
  const img = new Image()
  img.onload = () => resolve(img)
  img.onerror = reject
  img.src = src
})

// Parte un texto en líneas que quepan en `max` px con la fuente actual.
const wrap = (ctx, text, max) => {
  const lines = []
  let line = ""
  for(const word of text.split(/\s+/)){
    const test = line ? `${line} ${word}` : word
    if(ctx.measureText(test).width <= max || !line){ line = test } else { lines.push(line); line = word }
  }
  if(line){ lines.push(line) }
  return lines
}

const roundRect = (ctx, x, y, w, h, r) => {
  ctx.beginPath()
  ctx.roundRect(x, y, w, h, r)
}

export async function drawInviteCard(t) {
  await Promise.all([
    document.fonts.load(`80px ${DISPLAY}`),
    document.fonts.load(`600 30px ${TEXT}`),
    document.fonts.load(`700 30px ${TEXT}`),
  ]).catch(() => {})

  const canvas = document.createElement("canvas")
  canvas.width = W; canvas.height = H
  const ctx = canvas.getContext("2d")

  // Fondo del cartel y un par de confetis discretos.
  ctx.fillStyle = YELLOW
  ctx.fillRect(0, 0, W, H)
  ctx.fillStyle = "rgba(19,18,16,0.07)"
  for(const [x, y, r] of [[1110, 70, 60], [80, 590, 40], [640, 40, 14], [560, 600, 10]]){
    ctx.beginPath(); ctx.arc(x, y, r, 0, Math.PI * 2); ctx.fill()
  }

  // Marca: logo + dominio.
  const left = 72
  try { ctx.drawImage(await loadImage("/images/logo.svg"), left, 56, 64, 64) } catch(_e) {}
  ctx.fillStyle = INK
  ctx.font = `22px ${DISPLAY}`
  ctx.textBaseline = "middle"
  ctx.fillText(t.domain.toUpperCase(), left + 82, 89)

  // Bloque de texto (invitación, nombre del grupo, quién organiza y
  // detalles), medido primero para centrarlo en vertical.
  const maxWidth = 640
  let size = 100, lines
  do {
    ctx.font = `${size}px ${DISPLAY}`
    lines = wrap(ctx, t.group.toUpperCase(), maxWidth - 36)
    size -= 4
  } while((lines.length > 2 || lines.some(l => ctx.measureText(l).width > maxWidth - 36)) && size > 36)
  size += 4
  if(lines.length > 2){ lines = [lines[0], lines.slice(1).join(" ").slice(0, 18) + "…"] }
  const lineH = Math.round(size * 1.02)
  // Sin emojis dentro de la imagen: no todos los dispositivos los dibujan.
  const chips = [t.date, t.budget, t.mode].filter(Boolean)

  const kickerH = 30, nameH = lines.length * (lineH + 14) + (lines.length - 1) * 12
  const orgH = t.organizer ? 34 : 0, chipsH = chips.length ? 44 : 0
  const blockH = kickerH + 28 + nameH + 34 + orgH + (orgH ? 20 : 0) + chipsH
  let y = Math.max(150, Math.round(150 + (H - 150 - 40 - blockH) / 2))

  ctx.textBaseline = "alphabetic"
  ctx.fillStyle = INK
  ctx.font = `30px ${DISPLAY}`
  ctx.fillText(t.kicker.toUpperCase(), left, y + 26)
  y += kickerH + 28

  ctx.font = `${size}px ${DISPLAY}`
  for(const line of lines){
    const w = ctx.measureText(line).width
    ctx.fillStyle = INK
    ctx.fillRect(left, y, w + 36, lineH + 14)
    ctx.fillStyle = YELLOW
    ctx.fillText(line, left + 18, y + lineH - Math.round(size * 0.1))
    y += lineH + 14 + 12
  }
  y += 34 - 12

  ctx.fillStyle = INK
  if(t.organizer){
    ctx.font = `700 32px ${TEXT}`
    ctx.fillText(t.organizer, left, y + 26)
    y += orgH + 20
  }
  ctx.font = `700 22px ${TEXT}`
  let x = left
  for(const chip of chips){
    const w = ctx.measureText(chip).width + 34
    if(x + w > left + maxWidth){ break }
    roundRect(ctx, x, y, w, 44, 22)
    ctx.lineWidth = 2.5
    ctx.strokeStyle = INK
    ctx.stroke()
    ctx.fillText(chip, x + 17, y + 30)
    x += w + 10
  }

  // Boleto a la derecha: "¿A quién te tocará?" y la franja por rascar.
  ctx.save()
  ctx.translate(790 + 170, 315)
  ctx.rotate(3 * Math.PI / 180)
  ctx.translate(-170, -170)
  ctx.fillStyle = "rgba(0,0,0,0.18)"
  roundRect(ctx, 18, 22, 340, 330, 20); ctx.fill()
  ctx.fillStyle = INK
  roundRect(ctx, 0, 0, 340, 330, 20); ctx.fill()
  ctx.fillStyle = YELLOW
  for(const cx of [0, 340]){ ctx.beginPath(); ctx.arc(cx, 176, 18, 0, Math.PI * 2); ctx.fill() }
  ctx.fillStyle = YELLOW
  ctx.font = `18px ${DISPLAY}`
  ctx.fillText("Nº 0024", 30, 48)
  ctx.fillStyle = PAPER
  ctx.font = `700 26px ${TEXT}`
  wrap(ctx, t.ticket, 280).slice(0, 2).forEach((l, i) => ctx.fillText(l, 30, 92 + i * 32))
  ctx.save()
  roundRect(ctx, 30, 150, 280, 86, 12); ctx.clip()
  ctx.fillStyle = "#cfc6b4"; ctx.fillRect(30, 150, 280, 86)
  ctx.strokeStyle = "#bdb3a0"; ctx.lineWidth = 14
  for(let i = -100; i < 400; i += 28){ ctx.beginPath(); ctx.moveTo(30 + i, 236); ctx.lineTo(30 + i + 86, 150); ctx.stroke() }
  ctx.restore()
  ctx.fillStyle = INK
  for(let i = 0; i < 4; i++){ ctx.beginPath(); ctx.arc(120 + i * 34, 193, 6, 0, Math.PI * 2); ctx.fill() }
  ctx.setLineDash([8, 7]); ctx.strokeStyle = "rgba(244,239,230,0.35)"; ctx.lineWidth = 2
  ctx.beginPath(); ctx.moveTo(30, 262); ctx.lineTo(310, 262); ctx.stroke(); ctx.setLineDash([])
  ctx.fillStyle = YELLOW
  ctx.font = `22px ${DISPLAY}`
  ctx.fillText(t.cta.toUpperCase() + " →", 30, 302)
  ctx.restore()

  return canvas
}

const InviteImage = {
  mounted() { this.maybeUpload() },
  updated() { this.maybeUpload() },
  async maybeUpload() {
    const {key, storedKey} = this.el.dataset
    if(!key || key === storedKey || this.sending === key){ return }
    this.sending = key
    try {
      const canvas = await drawInviteCard(JSON.parse(this.el.dataset.texts))
      const png = canvas.toDataURL("image/png").split(",")[1]
      await this.pushEvent("invite-link:image", {png, key})
    } catch(_e) {
      // Sin imagen propia se comparte con la genérica: no es grave.
      this.sending = null
    }
  },
}

export default InviteImage
