// Aethera's own backdrops: silk, tiles, plates and embroidery from here, and wind, rain, glass and iron filings. Like the
// others each is a function of the film's time T, and each keeps quiet where the words stand.
'use strict'
const far = Math.max(W, H)
/** 0 in the middle, where the words are, 1 at the edges. */
const quiet = (x, y) => clamp(Math.pow(Math.max(Math.abs(x / W - 0.5) * 1.5, Math.abs(y / H - 0.46) * 2.15), 2.2) * 1.5)
const closed = points => { pen.beginPath(); points.forEach(([x, y], i) => pen[i ? 'lineTo' : 'moveTo'](x, y)); pen.closePath() }
const round = (n, make) => many(n, i => { const [a, r] = make(i); return [r * Math.cos(a), r * Math.sin(a)] })
/** Slow waves over the whole picture, −1…1. */
const drift = (x, y, T) => Math.sin(x / u * 0.034 + T * 0.23) * 0.5 + Math.sin(y / u * 0.047 - T * 0.17 + x / u * 0.012) * 0.5

/** A ring of petals. */
const petals = (n, inner, outer, wide, turn) => many(n, i => {
  const a = turn + i * 2 * Math.PI / n, d = wide * Math.PI / n
  pen.beginPath(); pen.moveTo(inner * Math.cos(a), inner * Math.sin(a))
  pen.quadraticCurveTo(outer * 0.8 * Math.cos(a - d), outer * 0.8 * Math.sin(a - d), outer * Math.cos(a), outer * Math.sin(a))
  pen.quadraticCurveTo(outer * 0.8 * Math.cos(a + d), outer * 0.8 * Math.sin(a + d), inner * Math.cos(a), inner * Math.sin(a)); pen.fill()
})
const disc = (r, stroke) => { pen.beginPath(); pen.arc(0, 0, r, 0, 7); stroke ? pen.stroke() : pen.fill() }
const at = (x, y, turn, inside) => { pen.save(); pen.translate(x, y); pen.rotate(turn); inside(); pen.restore() }

Object.assign(backdrops, {
  // Ikat silk: every thread is dyed on its own, so the edges of a shape never quite meet.
  atlas() {
    const w = u * 25, thread = u * 0.62, rows = Math.ceil(H / thread), jitter = many(rows * 3, () => random() - 0.5)
    const lens = (p, sharp) => Math.pow(Math.abs(Math.sin(p * Math.PI)), sharp)
    return T => { for (let r = 0; r < rows; r++) { const y = r * thread, a = clamp((Math.abs(y / H - 0.47) - (W > H ? 0.36 : 0.29)) * 9); if (a < 0.03) continue
      for (let c = -1; c <= W / w + 1; c++) { const p = y / (u * 46) + (c % 2 ? 0.5 : 0) + 0.02 * Math.sin(T * 0.5 + c), x = (c + 0.5) * w + u * 0.7 * Math.sin(T * 0.4 + y / u * 0.05)
        ;[[S.accent, 0.98, 0.7, 0], [S.accent2, 0.66, 0.9, 1], [S.ink, 0.4, 1.3, 2], [S.accent, 0.17, 1.8, 0]].forEach(([color, wide, sharp, k]) => { const half = w * 0.5 * wide * lens(p, sharp) + jitter[(r * 3 + k) % jitter.length] * u * 2.2; if (half > u * 0.5) { mix(color, a * (pale ? 0.8 : 0.62)); pen.fillRect(x - half, y, half * 2, thread * 0.94) } }) } } }
  },
  // Stars and crosses of a tiled wall; light runs over the lines.
  girih() {
    const s = u * 20, star = round(16, i => [i * Math.PI / 8, (i % 2 ? 0.383 : 0.5) * s]), small = round(16, i => [i * Math.PI / 8 + Math.PI / 8, (i % 2 ? 0.19 : 0.25) * s])
    return T => { for (let y = 0; y < H + s; y += s) for (let x = 0; x < W + s; x += s) { const a = quiet(x, y), light = 0.5 + 0.5 * Math.sin((x + y) / u * 0.045 - T * 0.9); if (a < 0.02) continue
      pen.lineWidth = u * 0.32; at(x, y, 0, () => { mix(S.accent, a * (0.35 + 0.55 * light)); closed(star); pen.stroke(); mix(S.accent2, a * 0.5); closed(small); pen.fill(); pen.lineWidth = u * 0.2; mix(S.accent, a * 0.45); disc(s * 0.1, true) })
      at(x + s / 2, y + s / 2, Math.PI / 4, () => { mix(S.accent, a * (0.3 + 0.4 * (1 - light))); closed(round(8, i => [i * Math.PI / 4, (i % 2 ? 0.13 : 0.29) * s])); pen.stroke() }) } }
  },
  // Embroidered suns with a vine between them.
  suzani() {
    const all = [[0.02, 0.06, 30], [0.98, 0.16, 21], [0.96, 0.94, 33], [0.06, 0.86, 19], [0.5, 1.02, 15], [0.52, -0.02, 14]]
    return T => {
      pen.lineCap = 'round'; pen.lineWidth = u * 0.7; mix(S.accent2, 0.55); all.forEach(([x, y], i) => { const [a, b] = all[(i + 1) % 4]; if (i > 3) return; pen.beginPath(); pen.moveTo(x * W, y * H); pen.quadraticCurveTo(lerp(x, a, 0.5) * W + (x < 0.5 ? -1 : 1) * u * 4, lerp(y, b, 0.5) * H, a * W, b * H); if (Math.abs(x - a) < 0.3) pen.stroke() })
      all.forEach(([x, y, r], i) => at(x * W, y * H, T * 0.05 * (i % 2 ? -1 : 1), () => { const R = r * u; mix(S.accent2, 0.85); petals(18, R * 0.7, R * 1.08, 0.75, 0); mix(S.accent, 0.95); disc(R * 0.74); mix(S.bg, 1); petals(14, R * 0.34, R * 0.68, 0.62, 0.2); mix(S.accent2, 0.95); disc(R * 0.34); mix(S.bg, 1); petals(8, R * 0.06, R * 0.28, 0.6, 0); mix(S.ink, 0.9); disc(R * 0.08) }))
    }
  },
  // A painted plate, ring inside ring, each turning its own way.
  kosa() { return T => {
    const R = Math.min(W * 0.52, H * 0.44); at(W * 0.97, H * 1.05, 0, () => { mix(S.accent, 0.95); disc(R); mix(S.bg, 1); disc(R * 0.965); mix(S.accent, 1); disc(R * 0.93)
      at(0, 0, T * 0.04, () => { mix(S.bg, 1); petals(28, R * 0.76, R * 0.91, 0.8, 0) }); mix(S.accent2, 1); disc(R * 0.74); mix(S.bg, 1); pen.lineWidth = u * 0.5; disc(R * 0.72, true)
      at(0, 0, -T * 0.06, () => { mix(S.bg, 1); petals(16, R * 0.44, R * 0.7, 0.72, 0); mix(S.accent, 1); petals(16, R * 0.48, R * 0.62, 0.42, 0) }); mix(S.accent, 1); disc(R * 0.42); at(0, 0, T * 0.09, () => { mix(S.bg, 1); petals(8, R * 0.05, R * 0.39, 0.9, 0); mix(S.accent2, 1); petals(8, R * 0.09, R * 0.27, 0.6, 0) }) })
    at(W * 0.97, H * 0.02, T * 0.05, () => { mix(S.accent, 0.9); disc(u * 17); mix(S.bg, 1); petals(12, u * 5, u * 16, 0.8, 0); mix(S.accent2, 1); disc(u * 4.4) }) } },
  // Compass needles in a wind that turns.
  needles() { return T => { const s = u * 6.4; pen.lineCap = 'round'; for (let y = s / 2; y < H; y += s) for (let x = s / 2; x < W; x += s) { const d = drift(x, y, T), a = d * 2.4 + 0.6, k = 0.12 + 0.5 * quiet(x, y), l = s * 0.36
    pen.lineWidth = u * 0.42; mix(S.ink, k * 0.8); pen.beginPath(); pen.moveTo(x, y); pen.lineTo(x - l * Math.cos(a), y - l * Math.sin(a)); pen.stroke(); mix(d > 0 ? S.accent : S.accent2, k + 0.1); pen.beginPath(); pen.moveTo(x, y); pen.lineTo(x + l * Math.cos(a), y + l * Math.sin(a)); pen.stroke() } } },
  // Iron filings between two poles that wander.
  field() { return T => { const poles = [[W * (0.16 + 0.05 * Math.sin(T * 0.4)), H * (0.14 + 0.03 * Math.cos(T * 0.5)), 1], [W * (0.84 + 0.05 * Math.cos(T * 0.35)), H * (0.88 + 0.03 * Math.sin(T * 0.45)), -1]], s = u * 3.7; pen.lineCap = 'round'; pen.lineWidth = u * 0.26
    for (let r = 0, y = 0; y < H + s; y += s * 0.86, r++) for (let x = (r % 2) * s / 2; x < W + s; x += s) { let fx = 0, fy = 0, near = 1e9; poles.forEach(([a, b, q]) => { const dx = x - a, dy = y - b, d = Math.hypot(dx, dy) + 1; fx += q * dx / (d * d); fy += q * dy / (d * d); near = Math.min(near, d) })
      const a = Math.atan2(fy, fx), k = clamp(u * 34 / near), l = s * (0.24 + 0.3 * k); mix(k > 0.75 ? S.accent : S.ink, 0.13 + 0.62 * k * k); pen.beginPath(); pen.moveTo(x - l * Math.cos(a), y - l * Math.sin(a)); pen.lineTo(x + l * Math.cos(a), y + l * Math.sin(a)); pen.stroke() }
    poles.forEach(([x, y, q]) => { mix(q > 0 ? S.accent : S.accent2, 1); pen.beginPath(); pen.arc(x, y, u * 4.6, 0, 7); pen.fill(); mix(S.bg, 1); pen.fillRect(x - u * 2, y - u * 0.4, u * 4, u * 0.8); if (q > 0) pen.fillRect(x - u * 0.4, y - u * 2, u * 0.8, u * 4) }) } },
  // Ink let into water.
  ink() { const drops = many(6, i => ({ x: i % 2 ? 1 - random() * 0.1 : random() * 0.1, y: (i + 0.4) / 6, parts: many(26, () => [random() * 6.3, random(), 0.25 + random() * 0.75, random() * 6]), c: [S.ink, S.accent, S.accent2][i % 3], at: i * 0.5 }))
    return T => drops.forEach(d => { const grown = 0.55 + 0.45 * ease(clamp((T - d.at) / 7)); d.parts.forEach(([a, r, z, p]) => { const R = u * 23 * grown * r, x = d.x * W + R * Math.cos(a + 0.1 * Math.sin(T * 0.3 + p)), y = d.y * H + R * Math.sin(a + 0.1 * Math.cos(T * 0.26 + p)), q = u * 13 * z * grown, g = pen.createRadialGradient(x, y, 0, x, y, q); g.addColorStop(0, d.c); g.addColorStop(0.55, d.c); g.addColorStop(1, 'transparent'); pen.globalAlpha = 0.085; pen.fillStyle = g; pen.beginPath(); pen.arc(x, y, q, 0, 7); pen.fill() }) }) },
  // Sand that the wind combs.
  dunes() { const grains = many(70, () => [random(), random(), 0.4 + random()]); return T => {
    mix(S.accent2, 0.9); pen.beginPath(); pen.arc(W * 0.76, H * 0.17, u * 9, 0, 7); pen.fill()
    many(4, i => { const top = x => H * (0.63 + i * 0.095) + u * (7 - i) * Math.sin(x / u * (0.03 + i * 0.006) + i * 2.1) + u * 2 * Math.sin(x / u * 0.071 + i), edge = many(61, k => [k * W / 60, top(k * W / 60)]); const g = pen.createLinearGradient(0, H * 0.55, 0, H); g.addColorStop(0, S.accent2); g.addColorStop(1, S.accent); pen.globalAlpha = 0.34 + i * 0.13; pen.fillStyle = g; closed([...edge, [W, H], [0, H]]); pen.fill()
      pen.lineWidth = u * 0.16; many(7, n => { mix(S.bg, 0.34 - n * 0.035); pen.beginPath(); edge.forEach(([x, y], k) => pen[k ? 'lineTo' : 'moveTo'](x, y + u * (1.2 + n * 1.7) + u * 0.5 * Math.sin(k * 0.8 + n + T * 0.8))); pen.stroke() }) })
    grains.forEach(([x, y, v]) => { mix(S.accent, 0.5); const X = (x + T * 0.09 * v) % 1; pen.fillRect(X * W, H * (0.6 + 0.36 * y) + u * Math.sin(T * 2 + x * 9), u * 1.1 * v, u * 0.18) }) } },
  // One long ribbon that turns over as it goes.
  ribbon() { return T => { [[0.12, 0, 13, 0.95], [0.9, 2.2, 15, 0.95]].forEach(([y0, p, wide, a]) => { const n = 90, side = i => { const k = i / n, x = lerp(-0.08, 1.08, k) * W, y = y0 * H + u * 9 * Math.sin(k * 5 + T * 0.45 + p) + u * 3 * Math.sin(k * 11 - T * 0.3), turn = k * 7 + T * 0.5 + p; return [x, y, Math.cos(turn), u * wide * 0.5] }
    for (let i = 0; i < n; i++) { const [x, y, c, w] = side(i), [x2, y2, c2, w2] = side(i + 1); pen.globalAlpha = a; pen.fillStyle = `color-mix(in srgb, ${c > 0 ? S.accent : S.accent2} ${Math.round(52 + 48 * Math.abs(c))}%, ${S.bg})`; closed([[x, y - w * c], [x2 + 1, y2 - w2 * c2], [x2 + 1, y2 + w2 * c2], [x, y + w * c]]); pen.fill() } }) } },
  // Three pieces of glass over a printed grid; what is under them is larger.
  lens() { return T => { const s = u * 4.6, glass = [[0.2, 0.16, 15, 0], [0.84, 0.3, 10, 2], [0.72, 0.88, 18, 4]].map(([x, y, r, p]) => [x * W + u * 5 * Math.sin(T * 0.3 + p), y * H + u * 4 * Math.cos(T * 0.26 + p), r * u])
    glass.forEach(([x, y, r]) => { const g = pen.createRadialGradient(x, y + r * 0.5, r * 0.4, x, y + r * 0.25, r * 1.35); g.addColorStop(0, S.ink); g.addColorStop(1, 'transparent'); pen.globalAlpha = 0.13; pen.fillStyle = g; pen.beginPath(); pen.arc(x, y + r * 0.25, r * 1.35, 0, 7); pen.fill() })
    for (let y = s / 2; y < H; y += s) for (let x = s / 2; x < W; x += s) { const g = glass.find(([a, b, r]) => Math.hypot(x - a, y - b) < r * 0.94); if (!g) { mix(S.ink, 0.17); pen.beginPath(); pen.arc(x, y, u * 0.3, 0, 7); pen.fill() } }
    glass.forEach(([a, b, r]) => { pen.save(); pen.beginPath(); pen.arc(a, b, r, 0, 7); pen.clip(); pen.globalAlpha = 1; pen.fillStyle = `color-mix(in srgb, ${S.accent2} 26%, ${S.bg})`; pen.fillRect(a - r, b - r, r * 2, r * 2); const z = 1.75; for (let y = Math.floor((b - r / z) / s) * s + s / 2 - s; y < b + r / z + s; y += s) for (let x = Math.floor((a - r / z) / s) * s + s / 2 - s; x < a + r / z + s; x += s) { const dx = x - a, dy = y - b, d = Math.hypot(dx, dy) / r, k = z * (1 + 0.35 * d * d); mix(S.accent, 0.95); pen.beginPath(); pen.arc(a + dx * k, b + dy * k, u * 0.68, 0, 7); pen.fill() }
      const g = pen.createLinearGradient(a - r, b - r, a + r, b + r); g.addColorStop(0, 'rgb(255 255 255 / .75)'); g.addColorStop(0.4, 'rgb(255 255 255 / 0)'); g.addColorStop(1, 'rgb(255 255 255 / .22)'); pen.globalAlpha = pale ? 0.9 : 0.4; pen.fillStyle = g; pen.fillRect(a - r, b - r, r * 2, r * 2); pen.restore(); mix('#fff', 0.85); pen.lineWidth = u * 0.3; pen.beginPath(); pen.arc(a, b, r, 2.7, 5.2); pen.stroke(); mix(S.accent, 0.4); pen.beginPath(); pen.arc(a, b, r, 5.4, 8.8); pen.stroke() }) } },
  // Planets on tilted paths.
  orbits() { const dust = many(90, () => [random(), random(), random()]); return T => { dust.forEach(([x, y, z]) => { mix(S.ink, 0.1 + 0.4 * z); pen.fillRect(x * W, y * H, u * 0.22, u * 0.22) }); const x0 = W * 0.5, y0 = H * 0.46, tilt = -0.42
    many(6, i => { const a = far * (0.24 + i * 0.105), b = a * 0.44, p = T * (0.34 - i * 0.04) + i * 1.9, x = a * Math.cos(p), y = b * Math.sin(p); pen.save(); pen.translate(x0, y0); pen.rotate(tilt); mix(S.accent2, 0.42); pen.lineWidth = u * 0.16; pen.beginPath(); pen.ellipse(0, 0, a, b, 0, 0, 7); pen.stroke(); mix(S.accent, 0.8); pen.lineWidth = u * 0.4; pen.beginPath(); pen.ellipse(0, 0, a, b, 0, p - 0.5, p); pen.stroke()
      mix(i % 2 ? S.accent : S.accent2, 1); pen.beginPath(); pen.arc(x, y, u * [1.4, 2.6, 1.9, 3.6, 2.2, 2.8][i], 0, 7); pen.fill(); if (i === 3) { mix(S.ink, 0.8); pen.lineWidth = u * 0.3; pen.beginPath(); pen.ellipse(x, y, u * 6, u * 1.7, 0.3, 0, 7); pen.stroke() } pen.restore() }) } },
  // Rain on a street, with rings where it lands.
  rain() { const all = many(150, () => [random(), random(), 0.5 + random() * 0.5]), rings = many(16, () => [random(), 0.86 + random() * 0.13, random()]); return T => { const g = pen.createLinearGradient(0, H * 0.8, 0, H); g.addColorStop(0, 'transparent'); g.addColorStop(1, S.accent2); pen.globalAlpha = 0.6; pen.fillStyle = g; pen.fillRect(0, H * 0.8, W, H * 0.2); pen.lineCap = 'round'
    all.forEach(([x, y, z]) => { const p = (y + T * 1.05 * z) % 1.1, X = (x + 0.06 * p) * W, Y = p * H * 0.92, l = u * 7 * z; mix(z > 0.93 ? S.accent : S.ink, 0.1 + 0.3 * z * (0.4 + quiet(X, Y))); pen.lineWidth = u * 0.17 * z; pen.beginPath(); pen.moveTo(X, Y); pen.lineTo(X - l * 0.12, Y - l); pen.stroke() })
    rings.forEach(([x, y, p]) => { const k = (T * 0.8 + p) % 1; mix(S.accent, 0.7 * (1 - k)); pen.lineWidth = u * 0.24; pen.beginPath(); pen.ellipse(x * W, y * H, u * 7 * k, u * 1.9 * k, 0, 0, 7); pen.stroke() }) } },
  // Folded paper that catches the light as it breathes.
  folds() { const s = u * 19, nx = Math.ceil(W / s) + 2, ny = Math.ceil(H / s) + 2, spots = many(nx * ny, i => [((i % nx) - 0.5 + (random() - 0.5) * 0.62) * s, (Math.floor(i / nx) - 0.5 + (random() - 0.5) * 0.62) * s]); return T => { for (let y = 0; y < ny - 1; y++) for (let x = 0; x < nx - 1; x++) { const i = y * nx + x, a = spots[i], b = spots[i + 1], c = spots[i + nx], d = spots[i + nx + 1]
    ;[[a, b, c], [b, d, c]].forEach((three, k) => { const cx = (three[0][0] + three[1][0] + three[2][0]) / 3, cy = (three[0][1] + three[1][1] + three[2][1]) / 3, light = 0.5 + 0.5 * Math.sin(i * 2.4 + k * 1.9 + T * 0.55), q = quiet(cx, cy); mix(light > 0.62 ? S.accent : light > 0.3 ? S.accent2 : S.ink, 0.03 + q * (0.25 + 0.6 * Math.abs(light - 0.5))); closed(three); pen.fill(); mix(pale ? '#fff' : S.ink, 0.1 + 0.4 * q); pen.lineWidth = u * 0.12; pen.stroke() }) } } },
  // A heavy curtain, drawn aside.
  curtain() { return T => { const n = 9, side = W * (H > W ? 0.15 : 0.12); [-1, 1].forEach(dir => many(n, i => { const w = side / n, bottom = 1 - i / n * 0.1, top = i * w, sway = u * 0.8 * Math.sin(T * 0.7 + i * 0.6), left = dir < 0 ? top : W - top - w; const g = pen.createLinearGradient(left, 0, left + w, 0); g.addColorStop(0, `color-mix(in srgb, ${S.accent2} 45%, #000)`); g.addColorStop(0.45, S.accent2); g.addColorStop(1, `color-mix(in srgb, ${S.accent2} 38%, #000)`)
      pen.globalAlpha = 1; pen.fillStyle = g; pen.beginPath(); pen.moveTo(left, 0); pen.lineTo(left + w + 1, 0); pen.quadraticCurveTo(left + w + sway * 0.4, H * 0.5, left + w + sway + 1, H * bottom); pen.lineTo(left + sway, H * bottom); pen.quadraticCurveTo(left + sway * 0.4, H * 0.5, left, 0); pen.fill() }))
    const deep = u * 9; many(Math.ceil(W / (u * 16)) + 1, i => { const x = i * u * 16, g = pen.createLinearGradient(0, 0, 0, deep); g.addColorStop(0, `color-mix(in srgb, ${S.accent2} 40%, #000)`); g.addColorStop(1, S.accent2); pen.globalAlpha = 1; pen.fillStyle = g; pen.beginPath(); pen.ellipse(x, 0, u * 9.4, deep + u * 0.4 * Math.sin(T + i), 0, 0, Math.PI); pen.fill(); mix(S.accent, 1); pen.lineWidth = u * 0.6; pen.stroke() })
    const g = pen.createRadialGradient(W / 2, H * 0.44, 0, W / 2, H * 0.44, far * 0.5); g.addColorStop(0, S.accent); g.addColorStop(1, 'transparent'); pen.globalAlpha = 0.14 + 0.02 * Math.sin(T * 1.3); pen.fillStyle = g; pen.fillRect(0, 0, W, H) } },
  // A market stall's striped roof, and lamps on a string.
  awning() { return T => { const n = W > H ? 14 : 8, w = W / n, h = H * (W > H ? 0.085 : 0.062); many(n, i => { const flutter = u * 0.7 * Math.sin(T * 1.6 + i * 0.8); mix(i % 2 ? S.sheet || S.bg : S.accent, 1); pen.fillRect(i * w, 0, w + 1, h); pen.beginPath(); pen.ellipse(i * w + w / 2, h, w / 2, u * 4 + flutter, 0, 0, Math.PI); pen.fill(); if (i % 2) { mix(S.ink, 0.3); pen.lineWidth = u * 0.2; pen.stroke() } })
    const y0 = H * 0.965, sag = x => y0 - u * 6 + u * 5 * Math.sin((x / W) * Math.PI * 2 % Math.PI); mix(S.ink, 0.7); pen.lineWidth = u * 0.25; pen.beginPath(); for (let x = 0; x <= W; x += u) pen[x ? 'lineTo' : 'moveTo'](x, sag(x)); pen.stroke()
    many(12, i => { const x = (i + 0.5) * W / 12, y = sag(x) + u * 1.6, k = 0.75 + 0.25 * Math.sin(T * 2 + i * 1.7), g = pen.createRadialGradient(x, y, 0, x, y, u * 5); g.addColorStop(0, S.accent2); g.addColorStop(1, 'transparent'); pen.globalAlpha = 0.35 * k; pen.fillStyle = g; pen.fillRect(x - u * 5, y - u * 5, u * 10, u * 10); mix(i % 2 ? S.accent : S.accent2, 1); pen.beginPath(); pen.arc(x, y, u * 1.2, 0, 7); pen.fill() }) } },
  // Cotton on the air.
  paxta() { const all = many(15, i => ({ x: random(), y: i / 15, r: 3 + random() * 4.6, p: random() * 6 })); return T => all.forEach(({ x, y, r, p }) => { const Y = ((y + T * 0.016 * (0.6 + r / 9)) % 1.16 - 0.08) * H, X = x * W + u * 4 * Math.sin(T * 0.4 + p); at(X, Y, 0.35 * Math.sin(T * 0.5 + p), () => { const R = r * u; pen.globalAlpha = 0.14 + 0.86 * quiet(X, Y); pen.fillStyle = S.accent; petals(3, 0, R * 1.5, 0.5, 0.52); pen.fillStyle = S.accent2; many(5, k => { const [a, b] = [R * 0.52 * Math.cos(k * 1.257 - 1.57), R * 0.52 * Math.sin(k * 1.257 - 1.57)]; pen.beginPath(); pen.arc(a, b, R * 0.56, 0, 7); pen.fill() }) }) }) },
  // A departures board: rows of flaps, one now and then turning over.
  board() { const signs = 'ABDEFGHIJKLMNOPQRSTUVXYZ0123456789'.split(''), w = u * 6.6, h = u * 9; return T => { pen.textAlign = 'center'; pen.textBaseline = 'middle'; pen.font = `700 ${u * 5.4}px Menlo`; const rows = Math.ceil(H / h)
    for (let r = 0; r < rows; r++) for (let c = 0; c < W / w; c++) { const x = c * w, y = r * h, a = quiet(x + w / 2, y + h / 2); if (a < 0.12) continue; const n = r * 31 + c * 17, beat = T * 0.55 + (n % 13) / 13, k = Math.floor(beat), f = clamp((beat - k) * 7); mix(S.accent2, a * 0.75); pen.beginPath(); pen.roundRect(x + u * 0.3, y + u * 0.3, w - u * 0.6, h - u * 0.6, u * 0.7); pen.fill(); const s = (n * 7 + k * 11) % 53
      if (s < signs.length) { pen.save(); pen.translate(x + w / 2, y + h / 2); pen.scale(1, f < 1 ? Math.abs(Math.cos(f * Math.PI)) : 1); mix(s % 9 ? S.ink : S.accent, a * 0.55); pen.fillText(signs[s], 0, u * 0.3); pen.restore() } mix('#000', a * 0.6); pen.fillRect(x, y + h / 2 - u * 0.09, w, u * 0.18) } } },
})
// A wire globe, turning at the edge of the frame.
backdrops.globe = () => T => { const R = Math.min(W * 0.62, H * 0.42), x0 = W * 0.92, y0 = H * 0.9, turn = T * 0.16, tilt = 0.38
  const spot = (lat, lon) => { const x = Math.cos(lat) * Math.sin(lon), y = Math.sin(lat), z = Math.cos(lat) * Math.cos(lon); return [x0 + R * x, y0 - R * (y * Math.cos(tilt) - z * Math.sin(tilt)), y * Math.sin(tilt) + z * Math.cos(tilt)] }
  const line = points => { for (let i = 1; i < points.length; i++) { const [a, b, z] = points[i - 1], [c, d] = points[i]; mix(S.accent, z > 0 ? 0.25 + 0.6 * z : 0.1); pen.beginPath(); pen.moveTo(a, b); pen.lineTo(c, d); pen.stroke() } }
  pen.lineWidth = u * 0.34; pen.lineCap = 'round'; many(12, i => line(many(49, k => spot((k / 24 - 1) * Math.PI / 2, i * Math.PI / 6 + turn)))); many(7, i => line(many(61, k => spot((i - 3) * 0.42, k * Math.PI / 30 + turn))))
  ;[[0.7, 0.4, 0], [0.1, 2.2, 1], [-0.3, 4.1, 0], [0.45, 5.2, 1]].forEach(([lat, lon, c]) => { const [x, y, z] = spot(lat, lon + turn); if (z < 0) return; mix(c ? S.accent : S.accent2, clamp(z * 3)); pen.beginPath(); pen.arc(x, y, u * 1.5, 0, 7); pen.fill() }) }
