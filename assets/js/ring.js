// "Tú pones las reglas": sorteo de prueba en la landing.
//
// Seis personas en círculo; cada hueco regala al siguiente (sentido
// horario), así que las flechas son fijas y lo que se mueve son los
// nombres. El sorteo busca un orden que cumpla los bloqueos activos.

const SLOTS = [
  [50, 12.5], [82.48, 31.25], [82.48, 68.75], [50, 87.5], [17.52, 68.75], [17.52, 31.25],
]

// Cada interruptor trae sus bloqueos desde la plantilla, con los nombres
// del idioma de la página: data-blocks="Emma>Jack,Jack>Emma".
const blocksOf = input =>
  (input.dataset.blocks || "")
    .split(",")
    .filter(Boolean)
    .map(pair => pair.split(">"))

const reducedMotion = () => window.matchMedia("(prefers-reduced-motion: reduce)").matches

const shuffle = list => {
  const a = list.slice()
  for(let i = a.length - 1; i > 0; i--){
    const j = Math.floor(Math.random() * (i + 1))
    ;[a[i], a[j]] = [a[j], a[i]]
  }
  return a
}

export const initRing = (root, controls) => {
  const nodes = Array.from(root.querySelectorAll(".draw-ring__node"))
  const people = nodes.map(n => n.dataset.person)
  const status = root.querySelector("[data-ring-status]")
  const rulesLabel = root.querySelector("[data-ring-rules]")
  const drawButton = controls.querySelector("[data-ring-draw]")
  const switches = Array.from(controls.querySelectorAll("[data-rule]"))
  let order = nodes.map(n => n.dataset.person)
  let busy = false

  controls.hidden = false

  const activeBlocks = () =>
    switches.filter(s => s.checked).flatMap(blocksOf)

  const valid = (candidate, blocks) =>
    candidate.every((giver, i) => {
      const receiver = candidate[(i + 1) % candidate.length]
      return !blocks.some(([g, r]) => g === giver && r === receiver)
    })

  // Personas afectadas por alguna regla activa: van en cian.
  const markRuled = () => {
    const ruled = new Set(activeBlocks().flat())
    nodes.forEach(n => n.classList.toggle("is-ruled", ruled.has(n.dataset.person)))
  }

  const place = () => {
    order.forEach((person, slot) => {
      const node = nodes[people.indexOf(person)]
      const [x, y] = SLOTS[slot]
      node.style.left = `${x}%`
      node.style.top = `${y}%`
    })
  }

  const draw = () => {
    if(busy){ return }
    const blocks = activeBlocks()
    let next = null
    for(let tries = 0; tries < 800 && !next; tries++){
      const candidate = shuffle(people)
      if(valid(candidate, blocks) && candidate.join() !== order.join()){ next = candidate }
    }
    if(!next){ return }

    busy = true
    const instant = reducedMotion()
    root.classList.remove("is-drawn")
    root.classList.add("is-drawing")
    order = next
    place()

    const settle = () => {
      root.classList.remove("is-drawing")
      void root.offsetWidth
      root.classList.add("is-drawn")
      status.textContent = root.dataset.labelDone || status.textContent
      rulesLabel.textContent = blocks.length
        ? (root.dataset.labelRules || "{n}").replaceAll("{n}", blocks.length)
        : root.dataset.labelNoRules || ""
      busy = false
    }
    instant ? settle() : setTimeout(settle, 720)
  }

  drawButton.addEventListener("click", draw)
  switches.forEach(s => s.addEventListener("change", () => { markRuled(); draw() }))
  markRuled()

  // Primer sorteo al entrar en pantalla, para que se vea moverse.
  if("IntersectionObserver" in window && !reducedMotion()){
    const io = new IntersectionObserver(entries => {
      if(entries.some(e => e.isIntersecting)){
        io.disconnect()
        setTimeout(draw, 500)
      }
    }, {threshold: 0.5})
    io.observe(root)
  }
}
