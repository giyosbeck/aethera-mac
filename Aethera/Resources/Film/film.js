// Draws one scene at any moment: seek(t) puts everything where it is at t, so a frame never depends on the one before.
'use strict'
const F = window.FILM, S = F.style, C = F.scene
const u = Math.min(F.w, F.h) / 100
const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x))
const ease = x => 1 - Math.pow(1 - clamp(x), 3)
/** 0 → 1 between two moments, eased. */
const between = (t, from, to) => ease((t - from) / (to - from))
const lerp = (a, b, x) => a + (b - a) * x
let seed = 7
const random = () => { seed = (seed * 16807) % 2147483647; return (seed - 1) / 2147483646 }
Math.random = random
const many = (n, make) => Array.from({ length: n }, (_, i) => make(i))
const el = (tag, cls, html) => { const e = document.createElement(tag); if (cls) e.className = cls; if (html != null) e.innerHTML = html; return e }
const safe = s => String(s ?? '').replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c])

/** −1…1, always the same for the same n. */
const noise = n => { const x = Math.sin(n * 127.1 + 11.7) * 43758.5453; return +((x - Math.floor(x)) * 2 - 1).toFixed(3) }

// — the words —
/** Splits a line into pieces that come in one after another; *stars* mark the key words. */
function words(text, at, step, letters) {
  let i = 0, key = false
  // Where a piece comes from, for the motions in which every piece has a way of its own.
  const own = n => ['assemble', 'weave', 'drop', 'gather'].includes(S.motion) ? `;--x:${noise(n)};--y:${noise(n + 50)};--s:${n % 2 ? -1 : 1}` : ''
  return String(text ?? '').split(/(\*[^*]+\*)/).filter(Boolean).map(part => {
    key = part.length > 2 && part.startsWith('*') && part.endsWith('*')
    // "250 000 000" is one word.
    const inner = (key ? part.slice(1, -1) : part).split(/((?<!\d)\s+|\s+(?!\d{3}(?!\d)))/).map(w => {
      if (!w || /^\s+$/.test(w)) return w ? ' ' : ''
      const piece = (x, n) => `<span class="w in" style="--at:${(at + n * step).toFixed(3)}s${own(n)}">${safe(x)}</span>`
      if (!letters) return piece(w, i++)
      return `<span style="white-space:nowrap">${[...w].map(ch => piece(ch, i++)).join('')}</span>`
    }).join('')
    return key ? `<em class="key" style="--at:${(at + i * step).toFixed(3)}s">${inner}</em>` : inner
  }).join('')
}
const letters = ['type', 'flip', 'glitch', 'flap', 'gather', 'ripple'].includes(S.motion)
const step = S.motion === 'type' ? 0.045 : letters ? 0.03 : 0.07
const title = (text, at = 0.12) => el('h1', '', words(S.caps ? String(text ?? '').toLocaleUpperCase(F.language) : S.lower ? String(text ?? '').toLocaleLowerCase(F.language) : text, at, step, letters))
const line = (tag, text, at, cls = '') => { const e = el(tag, 'in ' + cls, safe(text)); e.style.setProperty('--at', at + 's'); return e }
function icon(nodes, at, cls = 'art draw') {
  const box = el('div', cls); box.style.setProperty('--at', at + 's')
  box.innerHTML = `<svg viewBox="0 0 24 24">${(nodes || []).map(([tag, a], i) =>
    `<${tag} pathLength="1" style="--n:${i}" ${Object.entries(a).map(([k, v]) => `${k}="${safe(v)}"`).join(' ')}/>`).join('')}</svg>`
  return box
}
/** Moments for the things of a list: when the voice says them, or spread over the scene. */
const times = n => many(n, i => (F.at && F.at.length > 1 && F.at.length >= n) ? F.at[F.at.length - n + i] + 0.05 : 0.7 + i * Math.min(0.9, (F.seconds * 0.6) / Math.max(1, n)))

const put = (...all) => all.filter(Boolean)
/** What acts the thought out: one of our living pictures, otherwise a line icon. */
const picture = () => (C.act && act(C.act, 0.2)) || (C.icon && icon(C.icon, 0.05))
const beside = () => C.act && (F.w > F.h || (C.items || []).length < 4) && act(C.act, 0.2)
const scenes = {
  title: () => put(picture(), C.kicker && line('div', C.kicker, 0.1, 'kicker'), title(C.title, 0.25), C.text && line('p', C.text, 0.9)),
  statement: () => put(picture(), C.title && title(C.title, 0.15), C.text && line('p', C.text, 0.8)),
  number: () => put(count(C.number, C.unit), C.title && title(C.title, 0.5), C.text && line('p', C.text, 1)),
  list: () => put(beside(), C.title && title(C.title, 0.1), list(C.items, false)),
  steps: () => put(beside(), C.title && title(C.title, 0.1), list(C.items, true)),
  compare: () => put(C.title && title(C.title, 0.1), sides()),
  quote: () => put(quote(), C.text && line('p', '— ' + C.text, 1.2)),
  chart: () => put(C.title && title(C.title, 0.1), bars()),
  end: () => put(picture(), title(C.title, 0.15), rule(0.6), C.text && line('p', C.text, 0.8)),
}
const quote = () => { const e = el('div', 'quote'); e.append(title(C.title, 0.3)); return e }
const rule = at => { const e = el('div', 'rule wide-in'); e.style.setProperty('--at', at + 's'); return e }
function count(number, unit) {
  const e = el('div', 'num in'); e.style.setProperty('--at', '0.1s')
  // "1,200,000", "250.000": groups of three are one figure; in English "3.141" is not.
  const text = String(number ?? ''), found = text.replace(/\s/g, '').replace(/[1-9]\d{0,2}([.,])\d{3}(?:\1\d{3})*(?!\d)/, (m, mark) => F.language === 'en' && mark === '.' ? m : m.replace(/[.,]/g, '')).match(/\d+(?:[.,]\d+)?/)
  e.dataset.full = text + (unit ? ' ' + unit : '')
  e.textContent = e.dataset.full
  if (found) {
    const to = parseFloat(found[0].replace(',', '.')), digits = (found[0].split(/[.,]/)[1] || '').length
    counters.push(t => {
      const x = between(t, 0.1, 1.3)
      e.textContent = x >= 1 ? e.dataset.full : e.dataset.full.replace(/\d[\d\s.,]*\d|\d/, (to * x).toLocaleString(F.language === 'en' ? 'en' : 'ru', { minimumFractionDigits: digits, maximumFractionDigits: digits }))
    })
  }
  return e
}
function list(items, numbers) {
  const at = times((items || []).length), ul = el('ul')
  ;(items || []).forEach((x, i) => {
    const li = el('li', 'in', `<i>${numbers || !C.check ? i + 1 : ''}</i><span>${safe(x)}</span>`)
    li.style.setProperty('--at', at[i] + 's'); ul.append(li)
  })
  return ul
}
function sides() {
  const box = el('div', 'two'), at = times(2)
  ;[C.left, C.right].forEach((s, i) => {
    const e = el('section', 'in', `<h2>${safe(s && s.title)}</h2>` + ((s && s.items) || []).map(x => `<p>${safe(x)}</p>`).join(''))
    e.style.setProperty('--at', at[i] + 's'); box.append(e)
  })
  return box
}
function bars() {
  const all = C.bars || [], top = Math.max(1e-9, ...all.map(b => +b.value || 0))
  // Names too long to stand side by side: the bars lie, each under its name.
  const each = (F.w / u - (F.h > F.w * 1.1 ? 16 : 24) - (S.plate && S.plate !== 'none' ? 12 : 0)) / Math.max(1, all.length) - 3
  const lie = all.some(b => Math.max(String(b.label).length * 2.3, String(b.text ?? b.value).length * 3.5) > each), box = el('div', lie ? 'bars lie' : 'bars')
  all.forEach((b, i) => {
    const e = el('div', +b.value === top ? 'top' : ''), at = 0.5 + i * 0.14
    if (lie) {
      e.innerHTML = `<span class="in" style="--at:${at}s">${safe(b.label)}</span><u class="in" style="--at:${at + 0.4}s">${safe(b.text ?? b.value)}</u><s class="wide-in" style="--at:${at}s;width:${Math.max(2, 100 * (+b.value || 0) / top)}%"></s>`
      return box.append(e)
    }
    e.innerHTML = `<u class="in" style="--at:${at + 0.5}s">${safe(b.text ?? b.value)}</u><s class="grow" style="--at:${at}s;height:${Math.max(3, 74 * (+b.value || 0) / top)}%"></s><span>${safe(b.label)}</span>`
    box.append(e)
  })
  return box
}

// — backdrops: quiet things behind the words, the same movement from scene to scene —
const canvas = document.createElement('canvas'), pen = canvas.getContext('2d')
const mix = (color, a) => { pen.globalAlpha = a; pen.fillStyle = pen.strokeStyle = color }
const W = F.w, H = F.h
/** On a light ground the same colours are laid thinner, or the words sink in them. */
const pale = (n => 0.3 * (n >> 16) + 0.59 * ((n >> 8) & 255) + 0.11 * (n & 255) > 150)(parseInt(String(S.bg).slice(1), 16))
const backdrops = {
  plain() {},
  gradient() {
    const spots = many(4, i => ({ x: random(), y: random(), r: 0.55 + random() * 0.35, c: [S.accent, S.accent2, S.soft2 || S.accent, S.accent2][i], p: random() * 6 }))
    return T => spots.forEach(s => {
      const x = (s.x + 0.12 * Math.sin(T * 0.25 + s.p)) * W, y = (s.y + 0.1 * Math.cos(T * 0.21 + s.p)) * H, r = s.r * Math.max(W, H) * 0.75
      const g = pen.createRadialGradient(x, y, 0, x, y, r); g.addColorStop(0, s.c); g.addColorStop(1, 'transparent')
      pen.globalAlpha = pale ? 0.2 : 0.42; pen.fillStyle = g; pen.fillRect(0, 0, W, H)
    })
  },
  // Graph paper: small squares, every fifth line stronger.
  gridfine() { return () => { backdropLines(u * 3.2, 0.1); backdropLines(u * 16, 0.2) } },
  grid() { return T => { mix(S.ink, 0.1); pen.lineWidth = u * 0.12; const s = u * 8, o = (T * u * 1.2) % s
    pen.beginPath(); for (let x = -s + o; x < W + s; x += s) { pen.moveTo(x, 0); pen.lineTo(x, H) } for (let y = -s + o; y < H + s; y += s) { pen.moveTo(0, y); pen.lineTo(W, y) } pen.stroke() } },
  dots() { return T => { mix(S.ink, 1); const s = u * 5; for (let y = s / 2; y < H; y += s) for (let x = s / 2; x < W; x += s) {
    const k = 0.5 + 0.5 * Math.sin(x / u * 0.09 + y / u * 0.06 - T * 1.3); pen.globalAlpha = 0.06 + 0.2 * k; pen.beginPath(); pen.arc(x, y, u * (0.18 + 0.3 * k), 0, 7); pen.fill() } } },
  stars() { const all = many(170, () => [random(), random(), random()]); return T => { all.forEach(([x, y, z]) => { mix(z > 0.93 ? S.accent : S.ink, (0.25 + 0.6 * z) * (0.7 + 0.3 * Math.sin(T * 2 + z * 40)))
    pen.beginPath(); pen.arc(((x + T * 0.004 * (0.3 + z)) % 1) * W, y * H, u * (0.08 + 0.22 * z), 0, 7); pen.fill() })
    const g = pen.createRadialGradient(W * 0.5, H * 0.45, 0, W * 0.5, H * 0.45, Math.max(W, H) * 0.6); g.addColorStop(0, S.accent); g.addColorStop(1, 'transparent'); pen.globalAlpha = 0.13; pen.fillStyle = g; pen.fillRect(0, 0, W, H) } },
  rays() { return T => { mix(S.accent, 0.16); const n = 18, r = Math.hypot(W, H); for (let i = 0; i < n; i++) { const a = (i * 2 * Math.PI) / n + T * 0.05
    pen.beginPath(); pen.moveTo(W / 2, H * 0.46); pen.lineTo(W / 2 + r * Math.cos(a), H * 0.46 + r * Math.sin(a)); pen.lineTo(W / 2 + r * Math.cos(a + Math.PI / n), H * 0.46 + r * Math.sin(a + Math.PI / n)); pen.fill() } } },
  paper() { const fibres = many(900, () => [random() * W, random() * H, random() * 6.3, u * (0.4 + random() * 1.8)]); return () => { pen.lineWidth = u * 0.05; fibres.forEach(([x, y, a, l], i) => { mix(i % 2 ? '#000' : '#fff', 0.07)
    pen.beginPath(); pen.moveTo(x, y); pen.lineTo(x + l * Math.cos(a), y + l * Math.sin(a)); pen.stroke() }); shade(0.16) } },
  ruled() { return () => { mix(S.accent2, 0.3); pen.lineWidth = u * 0.14; pen.beginPath(); for (let y = u * 14; y < H; y += u * 6.4) { pen.moveTo(0, y); pen.lineTo(W, y) } pen.stroke(); mix(S.accent, 0.5); pen.beginPath(); pen.moveTo(u * 9, 0); pen.lineTo(u * 9, H); pen.stroke() } },
  blueprint() { return T => { backdropLines(u * 3, 0.08); backdropLines(u * 15, 0.2); mix(S.accent, 0.5); pen.lineWidth = u * 0.18; pen.beginPath(); pen.arc(W * 0.84, H * 0.14, u * 13, T * 0.2, T * 0.2 + 4.4); pen.stroke(); pen.beginPath(); pen.arc(W * 0.84, H * 0.14, u * 9, -T * 0.3, -T * 0.3 + 5); pen.stroke() } },
  halftone() { return T => { mix(S.accent, 0.9); const s = u * 3.4; for (let y = 0, r = 0; y < H + s; y += s * 0.86, r++) for (let x = (r % 2) * s / 2; x < W + s; x += s) {
    const k = clamp((y / H - 0.68 + 0.05 * Math.sin(T * 0.8 + x / W * 5)) * 2.6); if (k > 0.02) { pen.globalAlpha = 0.5; pen.beginPath(); pen.arc(x, y, s * 0.56 * k, 0, 7); pen.fill() } } } },
  waves() { return T => many(4, i => { mix([S.accent2, S.accent, S.accent2, S.accent][i], 0.2 + i * 0.07); const y0 = H * (0.62 + i * 0.1); pen.beginPath(); pen.moveTo(0, H)
    for (let x = 0; x <= W; x += u * 2) pen.lineTo(x, y0 + u * 5 * Math.sin(x / u * 0.055 + T * (0.5 + i * 0.12) + i * 1.7)); pen.lineTo(W, H); pen.fill() }) },
  rings() { return T => { pen.lineWidth = u * 0.3; many(9, i => { const r = ((i + (T * 0.35) % 1) / 9) * Math.max(W, H) * 0.75; mix(S.accent, 0.4 * (1 - r / (Math.max(W, H) * 0.75))); pen.beginPath(); pen.arc(W / 2, H * 0.46, r, 0, 7); pen.stroke() }) } },
  shapes() { const all = many(9, i => ({ x: (i % 3 + 0.2 + random() * 0.6) / 3, y: (Math.floor(i / 3) + 0.2 + random() * 0.6) / 3, s: 7 + random() * 13, k: i % 4, a: random() * 6, c: [S.accent, S.accent2, S.ink][i % 3] }))
    return T => all.forEach(o => { const edge = Math.min(1, Math.hypot(o.x - 0.5, o.y - 0.45) * 2.4); mix(o.c, 0.12 + 0.6 * edge * edge); pen.save(); pen.translate(o.x * W, o.y * H + u * 2 * Math.sin(T * 0.7 + o.a)); pen.rotate(o.a + T * 0.12); const s = u * o.s
      pen.beginPath(); if (o.k === 0) pen.arc(0, 0, s / 2, 0, 7); else if (o.k === 1) pen.rect(-s / 2, -s / 2, s, s); else if (o.k === 2) { pen.moveTo(0, -s / 2); pen.lineTo(s / 2, s / 2); pen.lineTo(-s / 2, s / 2) } else { pen.arc(0, 0, s / 2, 0, Math.PI) } pen.fill(); pen.restore() }) },
  scan() { return T => { mix(S.accent, 0.1); const g = pen.createRadialGradient(W / 2, H / 2, 0, W / 2, H / 2, Math.max(W, H) * 0.65); g.addColorStop(0, S.accent); g.addColorStop(1, 'transparent'); pen.fillStyle = g; pen.fillRect(0, 0, W, H)
    mix('#000', 0.24); for (let y = 0; y < H; y += u * 0.7) pen.fillRect(0, y, W, u * 0.3); mix(S.accent, 0.08); pen.fillRect(0, ((T * 0.13) % 1.2 - 0.1) * H, W, u * 9) } },
  floor() { return T => { const y0 = H * 0.66, g = pen.createLinearGradient(0, y0 - u * 38, 0, y0); g.addColorStop(0, S.accent2); g.addColorStop(1, S.accent); pen.globalAlpha = 0.85; pen.fillStyle = g; pen.save(); pen.beginPath(); pen.arc(W / 2, y0, u * 30, Math.PI, 0); pen.clip()
    pen.fillRect(0, 0, W, H); pen.fillStyle = S.bg; pen.globalAlpha = 1; many(6, i => pen.fillRect(0, y0 - u * (2.5 + i * 4), W, u * (1.5 - i * 0.2))); pen.restore(); mix(S.accent, 0.75); pen.lineWidth = u * 0.2; pen.beginPath()
    many(23, i => { pen.moveTo(W / 2 + (i - 11) * u * 4, y0); pen.lineTo(W / 2 + (i - 11) * u * 34, H) }); many(12, i => { const k = Math.pow((i + (T * 0.6) % 1) / 12, 2.4); pen.moveTo(0, y0 + k * (H - y0)); pen.lineTo(W, y0 + k * (H - y0)) }); pen.stroke() } },
  topo() { return T => { pen.lineWidth = u * 0.16; many(13, i => { mix(S.accent, 0.12 + 0.03 * (i % 4)); pen.beginPath(); for (let a = 0; a <= 6.4; a += 0.08) { const r = u * (6 + i * 9) * (1 + 0.14 * Math.sin(a * 3 + i * 0.4 + T * 0.1) + 0.08 * Math.sin(a * 5 - i * 0.3))
    pen[a ? 'lineTo' : 'moveTo'](W * 0.72 + r * Math.cos(a), H * 0.3 + r * Math.sin(a)) } pen.closePath(); pen.stroke() }) } },
  grain() { const specks = many(2600, () => [random(), random(), random()]); return T => { const g = pen.createLinearGradient(0, 0, W, H); g.addColorStop(0, S.accent2); g.addColorStop(0.55, S.bg); g.addColorStop(1, S.accent); pen.globalAlpha = 0.5; pen.fillStyle = g; pen.fillRect(0, 0, W, H)
    const j = Math.floor(T * 12) * 0.137; specks.forEach(([x, y, z]) => { mix(z > 0.5 ? '#fff' : '#000', 0.13); pen.fillRect(((x + j) % 1) * W, ((y + j * 1.7) % 1) * H, u * 0.22, u * 0.22) }) } },
  confetti() { const all = many(46, () => [random(), random(), random(), random() * 6]); return T => all.forEach(([x, y, z, a], i) => { mix([S.accent, S.accent2, S.ink][i % 3], 0.75); pen.save(); pen.translate((x + 0.02 * Math.sin(T + a)) * W, ((y + T * 0.05 * (0.5 + z)) % 1.05) * H); pen.rotate(a + T * (z - 0.4) * 2)
    pen.fillRect(-u * 0.9, -u * 0.4, u * 1.8, u * 0.8); pen.restore() }) },
  leaves() { const all = many(12, i => [i % 2 ? 1.02 : -0.02, i / 12 + random() * 0.05, 20 + random() * 16, random()]); return T => all.forEach(([x, y, s, k], i) => { mix(i % 3 ? S.accent2 : S.accent, 0.5); pen.save(); pen.translate(x * W, y * H); pen.rotate((x > 0.5 ? Math.PI : 0) + (k - 0.5) * 1.5 + 0.05 * Math.sin(T * 0.9 + i)); const l = u * s
    pen.beginPath(); pen.moveTo(0, 0); pen.quadraticCurveTo(l * 0.5, -l * 0.34, l, 0); pen.quadraticCurveTo(l * 0.5, l * 0.34, 0, 0); pen.fill(); pen.restore() }) },
  bokeh() { const all = many(24, () => [random(), random(), random(), random() * 6]); return T => all.forEach(([x, y, z, a], i) => { const r = u * (3 + 10 * z), cx = (x + 0.03 * Math.sin(T * 0.3 + a)) * W, cy = (y + 0.03 * Math.cos(T * 0.25 + a)) * H, g = pen.createRadialGradient(cx, cy, r * 0.5, cx, cy, r)
    g.addColorStop(0, i % 3 ? S.accent : S.accent2); g.addColorStop(1, 'transparent'); pen.globalAlpha = 0.1 + 0.16 * (1 - z); pen.fillStyle = g; pen.beginPath(); pen.arc(cx, cy, r, 0, 7); pen.fill() }) },
  silk() { return T => { pen.lineWidth = u * 0.12; many(46, i => { mix(i % 5 ? S.ink : S.accent, i % 5 ? 0.13 : 0.6); pen.beginPath(); for (let x = -u * 4; x <= W + u * 4; x += u * 3) pen[x < -u * 3 ? 'moveTo' : 'lineTo'](x, H * (0.2 + i * 0.0135) + u * 11 * Math.sin(x / W * 4.4 + T * 0.35 + i * 0.045) * Math.sin(x / W * 2.2 + i * 0.03)); pen.stroke() }) } },
  chalk() { const smears = many(16, () => [random() * W, random() * H, random() * 3, u * (14 + random() * 26)]); return () => { smears.forEach(([x, y, a, l]) => { mix('#fff', 0.022); pen.lineWidth = u * 9; pen.lineCap = 'round'; pen.beginPath(); pen.moveTo(x, y); pen.lineTo(x + l * Math.cos(a), y + l * Math.sin(a)); pen.stroke() }); shade(0.3) } },
  stripes() { return T => { mix(S.accent, 0.14); const s = u * 9, o = (T * u * 2) % (s * 2); pen.save(); pen.rotate(-0.5); for (let x = -H - W; x < W * 2 + H; x += s * 2) pen.fillRect(x + o, -W, s, H * 2 + W * 2); pen.restore() } },
  code() { const signs = '01<>{}[]/=+*'.split(''), all = many(26, i => [i / 26, random(), 0.4 + random()]); return T => { pen.font = `${u * 2.6}px Menlo`; all.forEach(([x, y, v]) => many(12, k => { mix(S.accent, 0.3 * (1 - k / 12)); pen.fillText(signs[(k * 7 + Math.floor(T * 3 * v)) % signs.length], x * W, (((y + T * 0.07 * v) % 1.2) - k * 0.026) * H) })) } },
  checker() { return T => { mix(S.accent, 0.16); const s = u * 12, o = (T * u * 1.5) % (s * 2); for (let y = -2; y * s < H + s * 2; y++) for (let x = -2; x * s < W + s * 2; x++) if ((x + y) % 2 === 0) pen.fillRect(x * s + o, y * s + o, s, s) } },
  layers() { return T => many(5, i => { pen.globalAlpha = 1; pen.fillStyle = [S.accent2, S.accent, S.accent2, S.accent, S.accent2][i]; pen.save(); pen.shadowColor = 'rgb(0 0 0 / .28)'; pen.shadowBlur = u * 2.4; pen.shadowOffsetY = -u * 0.5; pen.globalAlpha = 0.35 + i * 0.13; const y0 = H * (0.74 + i * 0.058); pen.beginPath(); pen.moveTo(-u * 3, H + u * 3)
    for (let x = -u * 3; x <= W + u * 3; x += u * 3) pen.lineTo(x, y0 + u * (3.6 * Math.sin(x / u * 0.05 + i * 2.1) + 1.6 * Math.sin(x / u * 0.13 + i)) + u * 0.5 * Math.sin(T * 0.6 + i)); pen.lineTo(W + u * 3, H + u * 3); pen.fill(); pen.restore() }) },
  tiles() { return T => { const s = u * 17; pen.lineWidth = u * 0.5; for (let y = 0; y < H; y += s) for (let x = 0; x < W; x += s) { mix(S.accent, 0.3); pen.strokeRect(x, y, s, s); pen.beginPath(); pen.arc(x, y, s * 0.42, 0, 1.571); pen.arc(x + s, y, s * 0.42, 1.571, 3.142); pen.stroke()
    pen.beginPath(); pen.arc(x + s, y + s, s * 0.42, 3.142, 4.712); pen.stroke(); pen.beginPath(); pen.arc(x, y + s, s * 0.42, 4.712, 6.283); pen.stroke(); pen.globalAlpha = 0.22 + 0.12 * Math.sin(T + x + y); pen.beginPath(); pen.arc(x + s / 2, y + s / 2, s * 0.1, 0, 7); pen.fill() } } },
  deco() { return T => { mix(S.accent, 0.5); pen.lineWidth = u * 0.22; pen.beginPath(); many(25, i => { const a = Math.PI + (Math.PI * i) / 24; pen.moveTo(W / 2 + u * 14 * Math.cos(a), H + u * 14 * Math.sin(a)); pen.lineTo(W / 2 + Math.max(W, H) * 0.72 * Math.cos(a), H + Math.max(W, H) * 0.72 * Math.sin(a)) }); pen.stroke()
    many(3, i => { pen.beginPath(); pen.arc(W / 2, H, u * (14 + i * 11) + u * 0.6 * Math.sin(T * 0.7 + i), Math.PI, 0); pen.stroke() }); backdrops.frame()() } },
  cells() { const all = many(38, () => [random() * W, random() * H, random() * 6]); return T => { const at = all.map(([x, y, a]) => [x + u * 5 * Math.sin(T * 0.4 + a), y + u * 5 * Math.cos(T * 0.35 + a)]); pen.lineWidth = u * 0.16
    at.forEach(([x, y], i) => at.map(([a, b], j) => [Math.hypot(a - x, b - y), a, b, j]).sort((p, q) => p[0] - q[0]).slice(1, 4).forEach(([, a, b, j]) => { if (j < i) return; mix(S.accent, 0.28); pen.beginPath(); pen.moveTo(x, y); pen.lineTo(a, b); pen.stroke() })); at.forEach(([x, y], i) => { mix(i % 5 ? S.accent : S.accent2, 0.6); pen.beginPath(); pen.arc(x, y, u * (0.4 + (i % 3) * 0.25), 0, 7); pen.fill() }) } },
  bricks() { return () => { const h = u * 6, w = u * 15; for (let y = 0, r = 0; y < H; y += h, r++) for (let x = -w; x < W + w; x += w) { mix(S.ink, 0.035 + 0.03 * (((x / w | 0) * 7 + r * 13) % 5) / 4); pen.fillRect(x + (r % 2) * w / 2 + u * 0.3, y + u * 0.3, w - u * 0.6, h - u * 0.6) } shade(0.45) } },
  stitch() { return () => { const s = u * 1.5; pen.lineWidth = u * 0.22; for (let y = s; y < H; y += s) for (let x = s; x < W; x += s) { const c = Math.round(x / s), r = Math.round(y / s), k = Math.abs((c % 24) - 12) + Math.abs((r % 24) - 12), edge = Math.abs(y / H - 0.5) * 2
    if (edge < 0.66 || !(k === 6 || k === 7 || k < 2)) continue; mix(k < 2 ? S.accent2 : S.accent, 0.85); pen.beginPath(); pen.moveTo(x - s * 0.36, y - s * 0.36); pen.lineTo(x + s * 0.36, y + s * 0.36); pen.moveTo(x + s * 0.36, y - s * 0.36); pen.lineTo(x - s * 0.36, y + s * 0.36); pen.stroke() } } },
  skyline() { const all = many(34, i => [i, 0.08 + random() * 0.24, random()]); return T => { const w = W / 34; all.forEach(([i, h, z]) => { mix(S.ink, 0.1 + 0.08 * z); pen.fillRect(i * w, H * (1 - h), w * 1.02, H * h); for (let y = H * (1 - h) + u * 1.2; y < H; y += u * 2.2) for (let x = 0; x < 3; x++) if (Math.sin(i * 91 + y + x * 7) > 0.35) {
    mix(S.accent, 0.35 + 0.35 * Math.max(0, Math.sin(T * 0.6 + i + y))); pen.fillRect(i * w + w * (0.16 + x * 0.27), y, w * 0.15, u * 0.7) } }) } },
  hills() { return T => { const sun = pen.createRadialGradient(W * 0.7, H * 0.52, 0, W * 0.7, H * 0.52, u * 60); sun.addColorStop(0, S.accent); sun.addColorStop(0.16, S.accent); sun.addColorStop(0.17, S.accent2); sun.addColorStop(1, 'transparent'); pen.globalAlpha = 0.5; pen.fillStyle = sun; pen.fillRect(0, 0, W, H)
    many(4, i => { pen.globalAlpha = 0.35 + i * 0.15; pen.fillStyle = `color-mix(in srgb, ${S.accent2} ${70 - i * 12}%, ${S.ink})`; pen.beginPath(); pen.moveTo(0, H); for (let x = 0; x <= W; x += u * 2) pen.lineTo(x, H * (0.66 + i * 0.085) + u * (5 - i) * (Math.sin(x / u * 0.045 + i * 2 + T * 0.05 * (i + 1)) + 0.4 * Math.sin(x / u * 0.12 + i))); pen.lineTo(W, H); pen.fill() }) } },
  bubbles() { const all = many(26, () => [random(), random(), 2 + random() * 8, random() * 6]); return T => all.forEach(([x, y, r, a], i) => { const cy = ((y - T * 0.03 * (0.4 + r / 10)) % 1.2 + 1.2) % 1.2 * H, cx = x * W + u * 2 * Math.sin(T * 0.8 + a); mix(i % 2 ? S.accent : S.accent2, 0.2); pen.beginPath(); pen.arc(cx, cy, u * r, 0, 7); pen.fill()
    mix('#fff', 0.5); pen.lineWidth = u * 0.3; pen.beginPath(); pen.arc(cx, cy, u * r * 0.74, 3.5, 4.4); pen.stroke() }) },
  squiggle() { const all = many(16, () => [random(), random(), random() * 6, random()]); return T => all.forEach(([x, y, a, z], i) => { const far = Math.abs(y - 0.45); if (far < 0.24) y = y < 0.45 ? y * 0.4 : 0.72 + (y - 0.45); mix([S.accent, S.accent2, S.ink][i % 3], 0.9); pen.lineWidth = u * 1.1; pen.lineCap = pen.lineJoin = 'round'; pen.save(); pen.translate(x * W, y * H); pen.rotate(a + 0.1 * Math.sin(T * 1.5 + a)); pen.beginPath()
    if (i % 3 === 0) many(7, k => pen[k ? 'lineTo' : 'moveTo'](k * u * 2, (k % 2) * u * 2.4)); else if (i % 3 === 1) pen.arc(0, 0, u * 2.2, 0, 7); else { pen.moveTo(0, -u * 2); pen.lineTo(u * 2.2, u * 1.8); pen.lineTo(-u * 2.2, u * 1.8); pen.closePath() } pen.stroke(); pen.restore() }) },
  aurora() { return T => { many(5, i => { const g = pen.createLinearGradient(0, H * 0.05, 0, H * 0.75); g.addColorStop(0, 'transparent'); g.addColorStop(0.4, i % 2 ? S.accent : S.accent2); g.addColorStop(1, 'transparent'); pen.fillStyle = g; for (let x = 0; x < W; x += u * 1.5) { const k = 0.5 + 0.5 * Math.sin(x / u * 0.05 * (1 + i * 0.3) + T * 0.4 + i * 2)
    pen.globalAlpha = 0.16 * k * k; pen.fillRect(x, H * 0.12 * Math.sin(x / u * 0.02 + T * 0.2 + i), u * 1.6, H * 0.8) } }) } },
  tape() { return T => { mix('#000', 0.2); for (let y = 0; y < H; y += u * 0.6) pen.fillRect(0, y, W, u * 0.22); const j = Math.floor(T * 10); many(5, i => { mix(i % 2 ? S.accent : S.accent2, 0.25); pen.fillRect(0, ((Math.sin(j * 12.9 + i * 78) * 43758.5 % 1) + 1) % 1 * H, W, u * (0.3 + (i % 3) * 0.4)) }); mix('#fff', 0.09); pen.fillRect(0, H * (1 - (T * 0.09) % 1.1), W, u * 5); shade(0.4) } },
  circuit() { const all = many(26, () => { let x = Math.round(random() * 24), y = Math.round(random() * 40); return [[x, y], ...many(4, i => (i % 2 ? (x += Math.round((random() - 0.5) * 12)) : (y += Math.round((random() - 0.5) * 14)), [x, y]))] }); return T => { const s = Math.max(W / 24, H / 40); all.forEach((p, i) => { mix(S.accent, 0.26); pen.lineWidth = u * 0.3; pen.beginPath(); p.forEach(([x, y], k) => pen[k ? 'lineTo' : 'moveTo'](x * s, y * s)); pen.stroke()
    pen.beginPath(); pen.arc(p[0][0] * s, p[0][1] * s, u * 0.7, 0, 7); pen.fill(); const k = (T * 0.8 + i * 0.37) % 4, a = p[Math.floor(k)], b = p[Math.floor(k) + 1], f = k % 1; mix(S.accent2, 0.9); pen.beginPath(); pen.arc(lerp(a[0], b[0], f) * s, lerp(a[1], b[1], f) * s, u * 0.6, 0, 7); pen.fill() }) } },
  route() { return T => { const lines = [[S.accent, 0.16], [S.accent2, 0.84], [S.ink, 0.92]]; pen.lineCap = pen.lineJoin = 'round'; lines.forEach(([c, y], i) => { mix(c, 0.85); pen.lineWidth = u * 1.7; const y0 = y * H, d = u * (i === 1 ? -7 : 7), path = [[-u * 5, y0], [W * 0.24, y0], [W * 0.36, y0 + d], [W * 0.66, y0 + d], [W * 0.78, y0], [W + u * 5, y0]]
    pen.beginPath(); path.forEach(([x, yy], k) => pen[k ? 'lineTo' : 'moveTo'](x, yy)); pen.stroke(); path.slice(1, -1).forEach(([x, yy]) => { pen.globalAlpha = 1; pen.fillStyle = S.bg; pen.beginPath(); pen.arc(x, yy, u * 1.7, 0, 7); pen.fill(); pen.strokeStyle = S.ink; pen.lineWidth = u * 0.5; pen.stroke(); pen.strokeStyle = c; pen.lineWidth = u * 1.7 }) }) } },
  cork() { const specks = many(1500, () => [random() * W, random() * H, random()]), pins = [[0.14, 0.1], [0.86, 0.13], [0.8, 0.88], [0.12, 0.85]]; return () => { specks.forEach(([x, y, z]) => { mix(z > 0.5 ? '#000' : '#fff', 0.1); pen.beginPath(); pen.arc(x, y, u * (0.1 + z * 0.4), 0, 7); pen.fill() }); mix(S.accent, 0.85); pen.lineWidth = u * 0.35; pen.beginPath(); pins.forEach(([x, y], i) => pen[i ? 'lineTo' : 'moveTo'](x * W, y * H)); pen.stroke()
    pins.forEach(([x, y]) => { pen.globalAlpha = 1; pen.beginPath(); pen.arc(x * W, y * H, u * 1.3, 0, 7); pen.fill() }); shade(0.45) } },
  rainbow() { return T => { const cols = [S.accent, S.accent2, S.ink, S.accent, S.accent2]; pen.lineWidth = u * 6.4; cols.forEach((c, i) => { mix(c, 0.8); pen.beginPath(); pen.arc(W * 0.02, H * 1.0, u * (30 + i * 6.6) + u * 0.4 * Math.sin(T + i), Math.PI, 0); pen.stroke() }) } },
  streaks() { const all = many(60, () => [random(), random(), 0.4 + random(), random()]); return T => all.forEach(([x, y, v, z]) => { const X = ((x + T * 0.5 * v) % 1.4 - 0.2) * W, l = u * (8 + 30 * z), g = pen.createLinearGradient(X - l, 0, X, 0); g.addColorStop(0, 'transparent'); g.addColorStop(1, z > 0.7 ? S.ink : S.accent); pen.globalAlpha = 0.55; pen.fillStyle = g; pen.fillRect(X - l, y * H, l, u * (0.14 + 0.5 * z)) }) },
  frame() { return () => { mix(S.ink, 0.85); pen.lineWidth = u * 0.4; pen.strokeRect(u * 4, u * 4, W - u * 8, H - u * 8); pen.lineWidth = u * 0.14; pen.strokeRect(u * 5.4, u * 5.4, W - u * 10.8, H - u * 10.8) } },
}
function backdropLines(s, a) { mix(S.ink, a); pen.lineWidth = u * 0.1; pen.beginPath(); for (let x = 0; x <= W; x += s) { pen.moveTo(x, 0); pen.lineTo(x, H) } for (let y = 0; y <= H; y += s) { pen.moveTo(0, y); pen.lineTo(W, y) } pen.stroke() }
function shade(a) { const g = pen.createRadialGradient(W / 2, H / 2, Math.min(W, H) * 0.4, W / 2, H / 2, Math.max(W, H) * 0.75); g.addColorStop(0, 'transparent'); g.addColorStop(1, '#000'); pen.globalAlpha = a; pen.fillStyle = g; pen.fillRect(0, 0, W, H) }

// — putting it together —
const counters = [], lively = []
function prepare() {
  const root = document.documentElement.style, set = (k, v) => root.setProperty('--' + k, v), stage = document.getElementById('stage')
  const vars = { u: u + 'px', bg: S.bg, ink: S.ink, accent: S.accent, accent2: S.accent2, sheet: S.sheet || S.bg, soft: `color-mix(in srgb, ${S.ink} 74%, ${S.bg})`, display: S.display, text: S.text, weight: S.weight || 700, big: S.big || 12,
    lead: S.lead || 1.06, track: S.track || '-.02em', case: S.caps ? 'uppercase' : 'none', slant: S.slant ? 'italic' : 'normal', round: (S.round ?? 1.6) * u + 'px', move: S.motion || 'rise', dur: ({ type: 0.01, stamp: 0.38, glitch: 0.3, step: 0.3, blur: 0.8, lift: 0.7, pop: 0.45, assemble: 0.95, drop: 0.7, unfold: 0.75, iris: 0.7, shutter: 0.55, neon: 0.75, gather: 0.9, hang: 1.4, ripple: 0.7, flap: 0.5, block: 0.8 }[S.motion] || 0.6) + 's',
    ease: { pop: 'ease-out', stamp: 'ease-out', glitch: 'steps(4)', step: 'steps(3)', type: 'linear', drop: 'linear', neon: 'linear', hang: 'ease-in-out', ripple: 'ease-out', flap: 'ease-in', block: 'cubic-bezier(.7,0,.2,1)' }[S.motion] || 'cubic-bezier(.16,1,.3,1)', leave: S.leave || 'leave', out: Math.max(0, F.seconds - 0.3) + 's', stroke: S.stroke || 1.3, under: S.plate && S.plate !== 'none' && S.plate !== 'glass' ? S.sheet : S.bg }
  Object.entries(vars).forEach(([k, v]) => set(k, v))
  const tall = F.h > F.w * 1.1
  Object.entries({ side: u * F.room.side + 'px', top: F.h * F.room.top + 'px', bottom: F.h * F.room.bottom + 'px' }).forEach(([k, v]) => set(k, v))
  document.body.className = [F.over ? 'over' : '', tall ? 'tall' : 'wide', S.layout || 'center', S.plate || 'none', S.mark || '', ...(S.extra || [])].join(' ').trim()
  canvas.width = W; canvas.height = H
  document.getElementById('back').append(canvas)
  back = (backdrops[S.backdrop] || backdrops.plain)() || (() => {})
  if (!F.custom) {
    stage.classList.add('ours')
    const parts = (scenes[C.kind] || scenes.statement)()
    const art = parts.filter(p => p.matches('.art, .act, .num')), rest = parts.filter(p => !art.includes(p))
    let box = stage
    if (S.plate && !['none', ''].includes(S.plate) && C.kind !== 'compare') { box = el('div', 'plate in'); box.style.setProperty('--at', '0s'); stage.append(box) }
    if (art.length && !tall && rest.length && !(F.over && F.w < F.h * 1.2)) { const row = el('div', 'row'), side = el('div', 'words'); side.append(...rest); row.append(...art, side); box.append(row) } else box.append(...parts)
    dark(() => { if (F.over) grow(stage); fit(stage) })
    if (F.opens) stage.querySelectorAll('h1 .in, h1 .key, .plate, .num').forEach(e => e.style.setProperty('--at', '-2s'))
  } else {
    stage.querySelectorAll('[data-act]').forEach(e => act(e.dataset.act, parseFloat(e.style.getPropertyValue('--at')) || 0, e))
    dark(() => shrink(stage))
  }
  if (F.chapters) chapterBar(tall)
  if (!F.last) stage.classList.add('leaves')
}
/** Measured without the glow: its room around the letters isn't the letters' own. */
function dark(measure) { const lit = document.body.classList.contains('glow'); document.body.classList.remove('glow'); try { return measure() } finally { document.body.classList.toggle('glow', lit) } }
/** A drawing over footage is seen for a few seconds, small: little in it is drawn larger, as long as no line breaks for it. */
function grow(stage) {
  document.getAnimations().forEach(a => { a.pause(); a.currentTime = 1e6 })
  const lines = () => [...stage.querySelectorAll('h1, h2, p, li span')].reduce((n, e) => n + Math.round(e.offsetHeight / parseFloat(getComputedStyle(e).lineHeight)), 0)
  const high = () => { const all = [...stage.children].map(e => e.getBoundingClientRect()); return Math.max(...all.map(r => r.bottom)) - Math.min(...all.map(r => r.top)) }
  const before = lines(), size = k => stage.style.setProperty('--u', u * k + 'px')
  for (let k = 1.06; k < 1.5; k += 0.06) {
    size(k)
    if (high() > stage.clientHeight * 0.88 || stage.scrollWidth > stage.clientWidth + 2 || lines() > before) return size(k - 0.06)
  }
}
let shrunk = 1
/** A drawing larger than its room: every size in it is made of --u, so a smaller --u makes the whole of it smaller. */
function shrink(stage) {
  document.getAnimations().forEach(a => { a.pause(); a.currentTime = 1e6 })
  if (typeof window.draw === 'function') try { window.draw(F.seconds) } catch { return }
  const room = () => stage.scrollHeight <= stage.clientHeight + 2 && stage.scrollWidth <= stage.clientWidth + 2 && over(stage) <= 2
  // No further: the smallest letters allowed (3.4) must stay readable (2.4, check).
  for (shrunk = 1; shrunk > 0.74 && !room();) stage.style.setProperty('--u', u * (shrunk -= 0.04) + 'px')
}
/** What stands too high isn't in scrollHeight. A <style> has no box, so it isn't asked. */
function over(stage) { return stage.getBoundingClientRect().top - Math.min(...[...stage.children].filter(e => e.getClientRects().length).map(e => e.getBoundingClientRect().top)) }
/** Words too long for the frame get smaller, never cut. */
function fit(stage) {
  // A figure never wraps, so it is brought to the width it has before anything else gets smaller for it.
  stage.querySelectorAll('.num').forEach(e => {
    const p = e.parentElement, s = getComputedStyle(p), free = (p.clientWidth - parseFloat(s.paddingLeft) - parseFloat(s.paddingRight)) * (p.matches('.row') && F.w > F.h ? 0.6 : 1)
    if (e.scrollWidth > free) e.dataset.size = e.style.fontSize = parseFloat(getComputedStyle(e).fontSize) * free / e.scrollWidth + 'px'
  })
  const h = [...stage.querySelectorAll('h1, li, .num, .two p, .two h2, .bars span, .bars u')], loose = u * 2.5, room = () => stage.scrollHeight <= stage.clientHeight + loose && over(stage) <= loose && h.every(e => e.scrollWidth <= e.clientWidth + 2) && stage.scrollWidth <= stage.clientWidth + loose
  document.getAnimations().forEach(a => { a.pause(); a.currentTime = 1e6 })
  for (let k = 1; k > 0.4 && !room(); k -= 0.06) h.concat([...stage.querySelectorAll('.art, .act, .bars:not(.lie)')]).forEach(e => { e.dataset.size ??= getComputedStyle(e)[e.matches('.art, .act, .bars') ? 'height' : 'fontSize']
    if (e.matches('.art, .act')) e.style.width = e.style.height = parseFloat(e.dataset.size) * k + 'px'; else if (e.matches('.bars')) e.style.height = parseFloat(e.dataset.size) * k + 'px'; else e.style.fontSize = parseFloat(e.dataset.size) * k + 'px' })
}
/** Where the film is: one bar a chapter, filling up; the name of the one that is on. */
function chapterBar(tall) {
  const box = el('div', 'chapters'), now = F.chapters.findIndex(c => F.start >= c.from - 0.01 && F.start < c.to - 0.01)
  box.style.top = tall ? '13.2%' : 'auto'; box.style.bottom = tall ? 'auto' : '3.4%'
  F.chapters.forEach((c, i) => {
    const e = el('div', i === now ? 'now' : '', `<s><b></b></s><span>${safe(c.title)}</span>`), fill = e.querySelector('b')
    e.style.flexGrow = Math.max(0.4, c.to - c.from); box.append(e)
    moving.push(t => { fill.style.width = 100 * clamp((F.start + t - c.from) / Math.max(0.1, c.to - c.from)) + '%' })
  })
  document.getElementById('front').append(box)
}
const moving = [], known = new Set(), still = ['plain', 'gridfine', 'paper', 'ruled', 'bricks', 'stitch', 'cork', 'frame']
let back = () => {}
/** Shows the moment t. Says how much moves then: 0 nothing, 1 only slow things behind the words, 2 the words. */
window.seek = t => {
  document.getAnimations().forEach(a => known.add(a))
  let busy = typeof window.draw === 'function' || lively.length > 0 || (counters.length > 0 && t < 1.4)
  known.forEach(a => {
    if (a.playState !== 'paused') a.pause()
    a.currentTime = t * 1000
    const k = a.effect.getComputedTiming(); busy ||= t * 1000 >= k.delay - 40 && t * 1000 <= k.delay + Math.min(1e9, k.activeDuration) + 40
  })
  moving.forEach(f => f(t))
  pen.clearRect(0, 0, W, H); back(F.start + t); pen.globalAlpha = 1
  counters.forEach(f => f(t))
  if (typeof window.draw === 'function') window.draw(t)
  return busy ? 2 : F.chapters || !still.includes(S.backdrop) ? 1 : 0
}
/** Runs by itself, over and over: a style's card under the pointer. */
window.play = () => { const from = performance.now(), go = () => { seek(((performance.now() - from) / 1000) % F.seconds); requestAnimationFrame(go) }; go() }
/** What is wrong with a drawn scene, in words the AI can act on. */
window.check = () => dark(() => {
  const out = [], stage = document.getElementById('stage'), box = stage.getBoundingClientRect(), k = box.width / Math.max(1, stage.offsetWidth)
  const texts = [...stage.querySelectorAll('*')].filter(e => [...e.childNodes].some(n => n.nodeType === 3 && n.textContent.trim()) && getComputedStyle(e).visibility !== 'hidden' && +getComputedStyle(e).opacity > 0.1)
  for (const e of texts) {
    const r = e.getBoundingClientRect(), what = e.textContent.trim().slice(0, 40)
    if (!r.width) continue
    const past = Object.entries({ left: box.left - r.left, right: r.right - box.right, top: box.top - r.top, bottom: r.bottom - box.bottom }).sort((a, b) => b[1] - a[1])[0], far = `${Math.ceil(past[1] / k / u)} u past the ${past[0]} edge of #stage`
    if (r.left < -2 || r.right > innerWidth + 2 || r.top < -2 || r.bottom > innerHeight + 2) out.push(`"${what}" leaves the picture: ${far}`)
    // A letter's box has room of its own above and below it.
    else if (r.bottom > box.bottom + 1.5 * u * k || r.top < box.top - 1.5 * u * k) out.push(`"${what}" is ${far}, where buttons or captions cover it`)
    // Letters inside an SVG are measured in its own units.
    const m = e.ownerSVGElement && e.getScreenCTM(), size = parseFloat(getComputedStyle(e).fontSize) * (m ? Math.hypot(m.a, m.b) : 1)
    if (size < u * 2.4) out.push(`"${what}" is too small to read (${Math.round(size)} px, least ${Math.round(u * 2.6)} px)`)
  }
  for (let i = 0; i < texts.length; i++) for (let j = i + 1; j < texts.length; j++) {
    if (texts[i].contains(texts[j]) || texts[j].contains(texts[i])) continue
    const a = texts[i].getBoundingClientRect(), b = texts[j].getBoundingClientRect(), w = Math.min(a.right, b.right) - Math.max(a.left, b.left), h = Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top)
    if (w > 0 && h > 0 && w * h > 0.35 * Math.min(a.width * a.height, b.width * b.height)) out.push(`"${texts[i].textContent.trim().slice(0, 30)}" and "${texts[j].textContent.trim().slice(0, 30)}" lie on each other`)
  }
  if (shrunk < 0.8) out.push(`the whole is too large for #stage and was made ${Math.round(100 - shrunk * 100)} % smaller: use fewer or smaller things`)
  if (!stage.innerText.trim() && !stage.querySelector('svg, canvas, img')) out.push('nothing is drawn')
  return [...new Set(out)].slice(0, 8)
})
