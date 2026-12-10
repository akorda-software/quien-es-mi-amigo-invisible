// Rasca y sortea: el boleto del hero de la landing.
//
// La capa se pinta en un <canvas> y se borra con "destination-out" bajo
// el puntero. Las virutas van en otro lienzo que sobresale del boleto
// para que caigan sobre el cartel. Al pasar del 50 % rascado la capa
// cae, el nombre se baraja… y aterriza en ••••: el secreto no se enseña.

const INK = "#131210"
const YELLOW = "#ffd23f"
const COAT_TONES = ["#d9d2c5", "#bdb5a6", "#e6e0d5", "#a79f90"]
const REVEAL_AT = 0.42
const FX_PAD = 56

const reducedMotion = () => window.matchMedia("(prefers-reduced-motion: reduce)").matches

// Baraja nombres dentro de `el` cada vez más despacio y vuelve al texto
// original, como una tómbola que se frena. `done` se llama al aterrizar.
export const shuffleText = (el, names, duration, done) => {
  if(!el || el.dataset.busy === "1"){ return }
  const final = el.dataset.final || el.textContent.trim()
  el.dataset.final = final
  if(!names.length || reducedMotion()){
    el.textContent = final
    done && done()
    return
  }
  el.dataset.busy = "1"
  el.classList.remove("is-stamped")
  el.classList.add("is-shuffling")
  const start = performance.now()
  let last = ""
  const tick = now => {
    const t = (now - start) / duration
    if(t >= 1){
      el.textContent = final
      el.classList.remove("is-shuffling")
      void el.offsetWidth
      el.classList.add("is-stamped")
      el.dataset.busy = "0"
      done && done()
      return
    }
    let next = last
    while(next === last){ next = names[Math.floor(Math.random() * names.length)] }
    last = next
    el.textContent = next
    setTimeout(() => requestAnimationFrame(tick), 45 + t * t * 220)
  }
  requestAnimationFrame(tick)
}

export const initScratch = (root, {onReveal} = {}) => {
  const paper = root.querySelector(".scratch__paper")
  const field = root.querySelector(".scratch__field")
  const canvas = root.querySelector(".scratch__canvas")
  const fx = root.querySelector(".scratch__fx")
  const coin = root.querySelector(".scratch__coin")
  const action = root.querySelector("[data-scratch-action]")
  const nameEl = root.querySelector("[data-scratch-name]")
  const serialEl = root.querySelector("[data-scratch-no]")
  const ctx = canvas.getContext("2d", {willReadFrequently: true})
  const fxCtx = fx.getContext("2d")
  const names = (nameEl?.dataset.names || "").split(",").filter(Boolean)
  // Textos ya traducidos por la plantilla (gettext), con respaldo en español.
  const labels = {
    pattern: (root.dataset.labelPattern || "Rasca").toUpperCase(),
    here: (root.dataset.labelHere || "Rasca aquí").toUpperCase(),
    reveal: root.dataset.labelReveal || "Destapar sin rascar",
    again: root.dataset.labelAgain || "Otro boleto",
  }

  let w = 0, h = 0, dpr = 1, brush = 32
  let revealed = false, drawing = false, touched = false
  let last = null, lastCheck = 0
  let flakes = [], fxRunning = false
  let hintFrame = null

  // Esquina del campo dentro del boleto (sin transformaciones: offsetLeft
  // ignora la rotación, que compartimos con el lienzo de virutas).
  const fieldOrigin = () => ({
    x: paper.offsetLeft + field.offsetLeft,
    y: paper.offsetTop + field.offsetTop,
  })

  const resize = () => {
    dpr = Math.min(window.devicePixelRatio || 1, 2)
    w = field.clientWidth
    h = field.clientHeight
    brush = Math.max(26, Math.min(42, w * 0.11))
    canvas.width = Math.round(w * dpr)
    canvas.height = Math.round(h * dpr)
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0)

    const fw = root.offsetWidth + FX_PAD * 2
    const fh = root.offsetHeight + FX_PAD * 2
    fx.width = Math.round(fw * dpr)
    fx.height = Math.round(fh * dpr)
    fx.style.width = `${fw}px`
    fx.style.height = `${fh}px`
    fxCtx.setTransform(dpr, 0, 0, dpr, 0, 0)
  }

  const drawCoat = () => {
    ctx.globalCompositeOperation = "source-over"
    ctx.clearRect(0, 0, w, h)

    // Látex metálico cálido: degradado, brillo diagonal y grano.
    const base = ctx.createLinearGradient(0, 0, w, h)
    base.addColorStop(0, COAT_TONES[0])
    base.addColorStop(0.45, COAT_TONES[1])
    base.addColorStop(0.7, COAT_TONES[2])
    base.addColorStop(1, COAT_TONES[3])
    ctx.fillStyle = base
    ctx.fillRect(0, 0, w, h)

    const sheen = ctx.createLinearGradient(0, h, w, 0)
    sheen.addColorStop(0.3, "rgba(255,255,255,0)")
    sheen.addColorStop(0.5, "rgba(255,255,255,0.35)")
    sheen.addColorStop(0.62, "rgba(255,255,255,0)")
    ctx.fillStyle = sheen
    ctx.fillRect(0, 0, w, h)

    const grains = Math.round((w * h) / 45)
    for(let i = 0; i < grains; i++){
      ctx.fillStyle = Math.random() > 0.5 ? "rgba(255,255,255,0.22)" : "rgba(19,18,16,0.07)"
      ctx.fillRect(Math.random() * w, Math.random() * h, 1.2, 1.2)
    }

    // "RASCA · RASCA ·" impreso en diagonal, como en los boletos reales.
    ctx.save()
    ctx.translate(w / 2, h / 2)
    ctx.rotate(-0.2)
    ctx.fillStyle = "rgba(19,18,16,0.11)"
    ctx.font = `12px "Archivo Black", sans-serif`
    const unit = `${labels.pattern} · `
    const row = unit.repeat(Math.ceil((w * 2.4) / (unit.length * 7.5)))
    for(let y = -h; y < h; y += 22){
      ctx.fillText(row, -w * 1.2 + (Math.abs(Math.round(y / 22)) % 2) * 28, y)
    }
    ctx.restore()

    // Moneda y "RASCA AQUÍ" al centro.
    const cx = w / 2, cy = h / 2
    ctx.fillStyle = "rgba(19,18,16,0.78)"
    ctx.font = `${Math.round(Math.max(18, w * 0.075))}px "Archivo Black", sans-serif`
    ctx.textAlign = "center"
    ctx.textBaseline = "middle"
    ctx.fillText(labels.here, cx, cy + h * 0.13, w * 0.9)
    ctx.beginPath()
    ctx.arc(cx, cy - h * 0.1, Math.max(14, w * 0.06), 0, Math.PI * 2)
    ctx.fillStyle = YELLOW
    ctx.fill()
    ctx.lineWidth = 2.5
    ctx.strokeStyle = INK
    ctx.stroke()
    ctx.beginPath()
    ctx.arc(cx, cy - h * 0.1, Math.max(9, w * 0.038), 0, Math.PI * 2)
    ctx.lineWidth = 1.5
    ctx.strokeStyle = "rgba(19,18,16,0.4)"
    ctx.stroke()
    ctx.textAlign = "start"
    ctx.textBaseline = "alphabetic"

    root.classList.add("is-ready")
  }

  // ---------------------------------------------------------------
  // Virutas
  // ---------------------------------------------------------------

  const spawnFlakes = (x, y, amount, spread = 1) => {
    if(reducedMotion()){ return }
    const o = fieldOrigin()
    for(let i = 0; i < amount; i++){
      flakes.push({
        x: o.x + x + FX_PAD + (Math.random() - 0.5) * brush * 0.6 * spread,
        y: o.y + y + FX_PAD + (Math.random() - 0.5) * brush * 0.6 * spread,
        vx: (Math.random() - 0.5) * 3.2,
        vy: -Math.random() * 2.6 - 0.4,
        s: 1.5 + Math.random() * 2.8,
        rot: Math.random() * Math.PI,
        vr: (Math.random() - 0.5) * 0.4,
        life: 1,
        color: COAT_TONES[Math.floor(Math.random() * COAT_TONES.length)],
      })
    }
    if(flakes.length > 420){ flakes.splice(0, flakes.length - 420) }
    if(!fxRunning){
      fxRunning = true
      requestAnimationFrame(stepFlakes)
    }
  }

  const stepFlakes = () => {
    const fw = fx.width / dpr, fh = fx.height / dpr
    fxCtx.clearRect(0, 0, fw, fh)
    flakes = flakes.filter(f => f.life > 0 && f.y < fh + 10)
    for(const f of flakes){
      f.vy += 0.22
      f.vx *= 0.98
      f.x += f.vx
      f.y += f.vy
      f.rot += f.vr
      f.life -= 0.012
      fxCtx.save()
      fxCtx.globalAlpha = Math.min(1, f.life * 1.6)
      fxCtx.translate(f.x, f.y)
      fxCtx.rotate(f.rot)
      fxCtx.fillStyle = f.color
      fxCtx.fillRect(-f.s / 2, -f.s / 3, f.s, f.s * 0.66)
      fxCtx.restore()
    }
    if(flakes.length){
      requestAnimationFrame(stepFlakes)
    } else {
      fxRunning = false
    }
  }

  // ---------------------------------------------------------------
  // Rascar
  // ---------------------------------------------------------------

  const scratchAt = (x, y) => {
    ctx.globalCompositeOperation = "destination-out"
    ctx.lineCap = "round"
    ctx.lineJoin = "round"
    ctx.lineWidth = brush
    ctx.beginPath()
    const from = last || {x: x - 0.01, y}
    ctx.moveTo(from.x, from.y)
    ctx.lineTo(x, y)
    ctx.stroke()

    // Borde mordido: el látex no se va en círculos perfectos.
    for(let i = 0; i < 4; i++){
      const a = Math.random() * Math.PI * 2
      const r = brush * (0.42 + Math.random() * 0.12)
      ctx.beginPath()
      ctx.arc(x + Math.cos(a) * r, y + Math.sin(a) * r, 1.5 + Math.random() * 3.5, 0, Math.PI * 2)
      ctx.fill()
    }

    const dist = Math.hypot(x - from.x, y - from.y)
    spawnFlakes(x, y, Math.min(5, Math.ceil(dist / 7)))
    last = {x, y}

    const now = performance.now()
    if(now - lastCheck > 180){
      lastCheck = now
      checkProgress()
    }
  }

  const checkProgress = () => {
    if(revealed || !w){ return }
    const {data} = ctx.getImageData(0, 0, canvas.width, canvas.height)
    const step = Math.max(1, Math.round(8 * dpr))
    let clear = 0, total = 0
    for(let y = 0; y < canvas.height; y += step){
      for(let x = 0; x < canvas.width; x += step){
        total++
        if(data[(y * canvas.width + x) * 4 + 3] < 64){ clear++ }
      }
    }
    if(total && clear / total >= REVEAL_AT){ reveal() }
  }

  const pointFrom = e => ({
    x: e.offsetX * (w / canvas.clientWidth),
    y: e.offsetY * (h / canvas.clientHeight),
  })

  canvas.addEventListener("pointerdown", e => {
    if(revealed){ return }
    touched = true
    stopHint()
    drawing = true
    last = null
    canvas.setPointerCapture(e.pointerId)
    root.classList.add("is-scratching")
    const p = pointFrom(e)
    scratchAt(p.x, p.y)
  })

  canvas.addEventListener("pointermove", e => {
    if(!drawing || revealed){ return }
    const p = pointFrom(e)
    scratchAt(p.x, p.y)
  })

  const endStroke = () => {
    if(!drawing){ return }
    drawing = false
    last = null
    root.classList.remove("is-scratching")
    checkProgress()
  }
  canvas.addEventListener("pointerup", endStroke)
  canvas.addEventListener("pointercancel", endStroke)
  canvas.addEventListener("lostpointercapture", endStroke)

  // ---------------------------------------------------------------
  // Destapar, sellar y volver a empezar
  // ---------------------------------------------------------------

  const reveal = () => {
    if(revealed){ return }
    revealed = true
    drawing = false
    stopHint()
    root.classList.remove("is-scratching")
    root.classList.add("is-revealed")
    // Lo que quedaba de capa se desprende de golpe.
    spawnFlakes(w / 2, h / 2, 70, w / brush)
    action.textContent = labels.again
    if(navigator.vibrate && touched){ navigator.vibrate(12) }
    setTimeout(() => {
      shuffleText(nameEl, names, 1100, () => {
        root.classList.add("is-sealed")
        onReveal && onReveal()
      })
    }, reducedMotion() ? 0 : 260)
  }

  const reset = () => {
    revealed = false
    touched = true
    last = null
    root.classList.remove("is-revealed", "is-sealed")
    const next = (parseInt(serialEl.textContent, 10) || 24) + 1
    serialEl.textContent = String(next).padStart(4, "0")
    drawCoat()
    action.textContent = labels.reveal
  }

  action.addEventListener("click", () => (revealed ? reset() : reveal()))

  // ---------------------------------------------------------------
  // Pista: una moneda rasca sola un zigzag si nadie ha tocado aún
  // ---------------------------------------------------------------

  const stopHint = () => {
    if(hintFrame){ cancelAnimationFrame(hintFrame) }
    hintFrame = null
    coin.classList.remove("is-visible")
  }

  const runHint = () => {
    if(touched || revealed || reducedMotion() || !w){ return }
    const pts = [
      [0.1, 0.26], [0.3, 0.2], [0.2, 0.36], [0.46, 0.26], [0.36, 0.42], [0.62, 0.3],
    ].map(([px, py]) => ({x: px * w, y: py * h}))
    const lengths = pts.slice(1).map((p, i) => Math.hypot(p.x - pts[i].x, p.y - pts[i].y))
    const totalLength = lengths.reduce((a, b) => a + b, 0)
    const duration = 1300
    const o = fieldOrigin()
    const start = performance.now()
    last = null
    coin.classList.add("is-visible")

    const frame = now => {
      if(touched || revealed){ return stopHint() }
      const t = Math.min(1, (now - start) / duration)
      const eased = 1 - Math.pow(1 - t, 2)
      let d = eased * totalLength, i = 0
      while(i < lengths.length - 1 && d > lengths[i]){ d -= lengths[i]; i++ }
      const k = lengths[i] ? d / lengths[i] : 0
      const x = pts[i].x + (pts[i + 1].x - pts[i].x) * k
      const y = pts[i].y + (pts[i + 1].y - pts[i].y) * k
      scratchAt(x, y)
      coin.style.transform =
        `translate(${o.x + x}px, ${o.y + y}px) translate(-50%, -50%) rotate(${eased * 540}deg)`
      if(t < 1){
        hintFrame = requestAnimationFrame(frame)
      } else {
        last = null
        setTimeout(stopHint, 220)
      }
    }
    hintFrame = requestAnimationFrame(frame)
  }

  // ---------------------------------------------------------------
  // Arranque
  // ---------------------------------------------------------------

  const setup = () => {
    resize()
    drawCoat()
    let lastSize = `${w}x${h}`
    new ResizeObserver(() => {
      const size = `${field.clientWidth}x${field.clientHeight}`
      if(size === lastSize){ return }
      lastSize = size
      resize()
      if(!revealed){ drawCoat() }
    }).observe(field)

    // La pista espera a que el boleto se vea y a que acabe la entrada.
    const io = new IntersectionObserver(entries => {
      if(entries.some(entry => entry.isIntersecting)){
        io.disconnect()
        setTimeout(runHint, 1500)
      }
    }, {threshold: 0.6})
    io.observe(root)
  }

  const fontReady = document.fonts
    ? document.fonts.load(`20px "Archivo Black"`).catch(() => null)
    : Promise.resolve()
  fontReady.then(setup)
}
