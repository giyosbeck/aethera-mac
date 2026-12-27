// Aethera's own living pictures: each acts one thought out (money leaks, a bridge is built, a wall falls). Every one is
// drawn on 100 × 100 in the look's colours and is a function of the seconds since it began, never of the frame before.
'use strict'
const shape = (parent, tag, marks = {}, cls = '') => {
  const e = document.createElementNS('http://www.w3.org/2000/svg', tag)
  Object.entries(marks).forEach(([k, v]) => e.setAttribute(k, v)); if (cls) e.setAttribute('class', cls)
  parent.append(e); return e
}
/** Classes: l line, h hot line, s soft line, b body (hides what is behind it), f hot fill, q second fill, i ink fill. */
const kit = g => ({
  group: () => shape(g, 'g'),
  path: (d, cls = 'l') => shape(g, 'path', { d }, cls),
  ring: (cx, cy, r, cls = 'l') => shape(g, 'circle', { cx, cy, r }, cls),
  box: (x, y, width, height, rx = 0, cls = 'l') => shape(g, 'rect', { x, y, width, height, rx }, cls),
})
const placed = (e, x, y, turn = 0, size = 1) => e.setAttribute('transform', `translate(${x} ${y}) rotate(${turn}) scale(${size})`)
const shown = (e, k) => { e.style.opacity = clamp(k) }
const traced = (e, k) => { e.setAttribute('pathLength', 1); e.style.strokeDasharray = '1 1'; e.style.strokeDashoffset = 1 - clamp(k); e.style.opacity = k > 0.001 ? 1 : 0 }
const falling = (t, from, long) => { const x = clamp((t - from) / long); return x * x }
/** Lands with one small bounce. */
const landing = (t, from, long) => { const x = clamp((t - from) / long); return x < 0.7 ? Math.pow(x / 0.7, 2) : 1 - 0.12 * Math.sin((x - 0.7) / 0.3 * Math.PI) }
/** A surface with small waves between two sides, down to a floor. */
const water = (left, right, y, floor, t, high = 1.2) => `M${left} ${y}` + many(13, i => { const x = left + (right - left) * i / 12; return `L${x.toFixed(2)} ${(y + high * Math.sin(i * 0.9 + t * 2.6)).toFixed(2)}` }).join('') + `L${right} ${floor}L${left} ${floor}Z`
const rounded = (cx, cy, r, a) => [cx + r * Math.cos(a), cy + r * Math.sin(a)]

function battery(g, up) {
  const k = kit(g), shell = k.box(12, 32, 68, 38, 8, 'l'), cap = k.path('M86 44V58'), cells = many(4, i => k.box(18 + i * 14.6, 38, 11.8, 26, 3, 'f')), spark = up ? k.path('M52 12L40 34H50L46 52L62 28H52Z', 'b') : null, z = up ? [] : many(3, i => k.path('M0 0H7L0 8H7', 's'))
  return t => {
    traced(shell, between(t, 0, 0.7)); traced(cap, between(t, 0.5, 0.8))
    cells.forEach((c, i) => shown(c, up ? between(t, 0.8 + i * 0.5, 1.1 + i * 0.5)  : t < 0.8 ? between(t, 0.3 + i * 0.1, 0.6 + i * 0.1) : i ? 1 - between(t, 1 + (3 - i) * 0.7, 1.2 + (3 - i) * 0.7) : t > 3 ? 0.45 + 0.55 * Math.sign(Math.sin(t * 6)) * 0.9 : 1))
    if (spark) { shown(spark, between(t, 0.5, 0.8)); spark.setAttribute('transform', `translate(0 ${1.4 * Math.sin(t * 2.4)})`) }
    z.forEach((e, i) => { const p = (t * 0.4 + i / 3) % 1; placed(e, 60 + p * 16 + i * 2, 28 - p * 22, 0, 0.7 + p * 0.5); shown(e, t > 2.6 ? Math.sin(p * Math.PI) : 0) })
  }
}

const acts = {
  leak(g) {
    const k = kit(g), inside = k.path('', 'f'), pail = k.path('M26 14L33 66H67L74 14'), rim = k.path('M22 14H78'), handle = k.path('M26 14C30 -4 70 -4 74 14', 's')
    const drops = many(5, () => k.path('M0 -3.4C2 -0.6 2.4 0.4 2.4 1.4A2.4 2.4 0 1 1 -2.4 1.4C-2.4 0.4 -2 -0.6 0 -3.4Z', 'f')), pool = shape(g, 'ellipse', { cx: 50, cy: 95, ry: 2.4 }, 'f')
    return t => {
      ;[pail, rim, handle].forEach((e, i) => traced(e, between(t, i * 0.1, 0.6 + i * 0.1)))
      const y = lerp(24, 58, clamp((t - 0.6) / 6)), side = (y - 14) * 7 / 52
      inside.setAttribute('d', water(27 + side, 73 - side, y, 65, t).replace(/L[\d.]+ 65L[\d.]+ 65Z$/, 'L66.2 65L33.8 65Z')); shown(inside, between(t, 0.3, 0.8))
      drops.forEach((d, i) => { const p = (t * 0.8 + i / 5) % 1; placed(d, 50, 69 + 25 * p * p); shown(d, t > 0.7 + i * 0.2 ? 1 - Math.pow(p, 8) : 0) })
      pool.setAttribute('rx', 24 * between(t, 1, 6)); shown(pool, between(t, 1, 1.4))
    }
  },
  fill(g) {
    const k = kit(g), inside = k.path('', 'f'), jar = k.path('M30 22V80Q30 90 40 90H60Q70 90 70 80V22'), lid = k.path('M26 22H74M34 14H66'), drop = k.path('M0 -4C2.4 -0.6 2.8 0.4 2.8 1.6A2.8 2.8 0 1 1 -2.8 1.6C-2.8 0.4 -2.4 -0.6 0 -4Z', 'f')
    const bubbles = many(5, i => k.ring(0, 0, 1 + i % 3 * 0.5, 's')), marks = many(4, i => k.path(`M62 ${34 + i * 13}H70`, 's'))
    return t => {
      traced(jar, between(t, 0, 0.8)); traced(lid, between(t, 0.3, 0.9)); marks.forEach((m, i) => traced(m, between(t, 0.6 + i * 0.1, 0.9 + i * 0.1)))
      const y = lerp(88, 32, between(t, 0.7, 5)); inside.setAttribute('d', water(31.5, 68.5, y, 88.5, t, clamp((88 - y) / 8))); shown(inside, between(t, 0.7, 0.9))
      const p = (t * 1.1) % 1; placed(drop, 50, lerp(2, y - 3, p * p)); shown(drop, t > 0.5 && t < 5 ? 1 : 0)
      bubbles.forEach((b, i) => { const q = (t * 0.35 + i / 5) % 1; placed(b, 38 + i * 6 + Math.sin(t * 2 + i), lerp(86, y + 4, q)); shown(b, y < 74 ? Math.sin(q * Math.PI) : 0) })
    }
  },
  scale(g) {
    const k = kit(g), foot = k.path('M50 22V86M34 88H66'), beam = k.path('M-34 0H34', 'l'), knob = k.ring(50, 22, 2.6, 'f')
    const pans = many(2, () => { const p = k.group(), w = kit(p); w.path('M0 0L-13 26M0 0L13 26', 's'); w.path('M-15 26H15Q12 35 0 35Q-12 35 -15 26Z', 'b'); return p })
    const heavy = shape(pans[1], 'rect', { x: -7.5, width: 15, height: 14, rx: 2 }, 'f'), light = many(3, i => shape(pans[0], 'circle', { cx: -7 + i * 7, r: 3.2 }, 'q'))
    return t => {
      traced(foot, between(t, 0, 0.6)); shown(knob, between(t, 0.3, 0.6))
      light.forEach((e, i) => { e.setAttribute('cy', lerp(-26, 22.6, landing(t, 0.6 + i * 0.16, 0.5))); shown(e, t > 0.6 + i * 0.16 ? 1 : 0) })
      heavy.setAttribute('y', lerp(-34, 11.6, landing(t, 1.7, 0.5))); shown(heavy, t > 1.7 ? 1 : 0)
      const a = -9 * between(t, 0.9, 1.5) + 24 * between(t, 2, 2.6) + 4 * Math.sin((t - 2) * 5) * Math.exp(-Math.max(0, t - 2) * 1.4) * (t > 2 ? 1 : 0) + 0.8 * Math.sin(t * 1.3), r = a * Math.PI / 180
      placed(beam, 50, 22, a); traced(beam, between(t, 0.2, 0.7))
      pans.forEach((p, i) => { const s = i ? 1 : -1; placed(p, 50 + s * 34 * Math.cos(r), 22 + s * 34 * Math.sin(r), Math.sin(t * 1.7 + i) * 1.4); shown(p, between(t, 0.4, 0.8)) })
    }
  },
  domino(g) {
    const k = kit(g), floor = k.path('M6 84H94', 's'), all = many(7, i => { const e = k.group(), w = kit(e); w.box(-6, -30, 6, 30, 1.4, i === 6 ? 'f' : 'b'); if (i < 6) w.path('M-4.6 -15H-1.4', 's'); return e }), finger = k.ring(0, 0, 4, 'f')
    return t => {
      traced(floor, between(t, 0, 0.5)); placed(finger, lerp(-6, 5, between(t, 0.5, 1)) - 5 * between(t, 1.1, 1.5), 58); shown(finger, 1 - between(t, 1.2, 1.6))
      all.forEach((e, i) => { const up = between(t, 0.1 + i * 0.05, 0.4 + i * 0.05), a = (i === 6 ? 90 : 59) * falling(t, 1 + i * 0.2, i === 6 ? 0.5 : 0.36); placed(e, 15.5 + i * 9, lerp(100, 84, up), a); shown(e, up) })
    }
  },
  funnel(g) {
    const k = kit(g), balls = many(15, i => ({ e: k.ring(0, 0, 2.6, i % 5 ? 's' : 'f'), x: 16 + (i * 37) % 68, i })), body = k.path('M12 20H88L58 56V80L42 74V56Z'), out = k.path('M36 94H64', 's')
    return t => {
      traced(body, between(t, 0, 0.9)); traced(out, between(t, 0.6, 1))
      balls.forEach(({ e, x, i }) => {
        const p = (t * 0.24 + i / 15) % 1, good = i % 5 === 0, y = p < 0.55 ? lerp(-4, 50, p / 0.55) : good ? lerp(50, 91, Math.pow((p - 0.55) / 0.45, 1.6)) : 50 + 4 * (p - 0.55)
        const near = clamp((y - 14) / 38); placed(e, lerp(x, 50 + (x - 50) * 0.12, near), y); shown(e, (t < 0.7 ? 0 : between(t, 0.7, 1.1)) * (good || p < 0.55 ? 1 : 1 - (p - 0.55) * 7))
      })
    }
  },
  gears(g) {
    const wheel = (n, r) => { const d = many(n * 4, i => { const [x, y] = rounded(0, 0, i % 4 < 2 ? r + 3.4 : r - 2, (i + (i % 4 < 2 ? 0.1 : -0.1)) * Math.PI / (n * 2)); return (i ? 'L' : 'M') + x.toFixed(2) + ' ' + y.toFixed(2) }).join('') + 'Z'; return d }
    const k = kit(g), all = [[36, 40, 14, 23, 'b'], [73.5, 58.5, 10, 16.4, 'f'], [45, 79.5, 8, 13, 'b']].map(([x, y, n, r, cls], i) => { const e = k.group(), w = kit(e); w.path(wheel(n, r), cls); w.ring(0, 0, r * 0.34, cls === 'f' ? 'b' : 's'); return { e, x, y, n, i } })
    return t => { const run = t < 0.8 ? t * t / 1.6 : t - 0.4; all.forEach(({ e, x, y, n, i }) => { placed(e, x, y, (i ? -1 : 1) * run * 420 / n + [0, 5, 14][i]); shown(e, between(t, i * 0.15, 0.4 + i * 0.15)) }) }
  },
  climb(g) {
    const k = kit(g), stairs = k.path('M6 92H22V78H38V64H54V50H70V36H94'), flag = k.group(), f = kit(flag), pole = f.path('M0 0V-28'), cloth = f.path('', 'f'), hero = k.ring(0, 0, 5, 'f'), dust = many(5, i => k.path(`M${10 + i * 16} ${96 - i * 14}h6`, 's'))
    placed(flag, 86, 36)
    return t => {
      traced(stairs, between(t, 0, 1)); traced(pole, between(t, 0.7, 1.1))
      const s = clamp((t - 0.9) / 0.55, 0, 4), n = Math.floor(s), p = s - n, move = ease(p), hop = 4 * p * (1 - p) * 11
      placed(hero, 14 + 16 * (n + move), 86.4 - 14 * (n + move) - hop); shown(hero, between(t, 0.6, 0.9))
      dust.forEach((d, i) => shown(d, i < 5 && t > 0.9 + i * 0.55 ? 1 - between(t, 0.9 + i * 0.55, 1.4 + i * 0.55) : 0))
      const up = between(t, 3.1, 3.6), w = 1.6 * Math.sin(t * 5); cloth.setAttribute('d', `M0 -28Q7 ${-30 + w} 16 ${-25 + w}Q8 ${-20 - w} 0 -16Z`); shown(cloth, up)
    }
  },
  plant(g) {
    const k = kit(g), ground = k.path('M14 90H86', 's'), pot = k.path('M34 74H66L62 94H38Z', 'b'), all = k.group(), w = kit(all), stem = w.path('M0 0C0 -18 -5 -30 0 -52')
    const leaves = [[-1.6, -14, -1], [-2.6, -25, 1], [-1.6, -37, -1]].map(([x, y, s]) => { const e = w.path('M0 0C8 -12 20 -12 26 -8C20 2 8 4 0 0Z', 'f'); return { e, x, y, s } }), bloom = many(6, () => w.path('M0 0C-5 -5 -4 -12 0 -13C4 -12 5 -5 0 0Z', 'q')), heart = w.ring(0, -52, 3, 'i')
    return t => {
      traced(ground, between(t, 0, 0.5)); shown(pot, between(t, 0.1, 0.5)); traced(stem, between(t, 0.5, 2)); placed(all, 50, 75, 2.2 * Math.sin(t * 1.1) * between(t, 1, 3))
      leaves.forEach(({ e, x, y, s }, i) => { const up = between(t, 1 + i * 0.35, 1.7 + i * 0.35); e.setAttribute('transform', `translate(${x} ${y}) scale(${s * up} ${up}) rotate(${-10 + 4 * Math.sin(t * 1.4 + i)})`); shown(e, up > 0.01 ? 1 : 0) })
      bloom.forEach((e, i) => { const up = between(t, 2.1 + i * 0.05, 2.8 + i * 0.05); placed(e, 0, -52, i * 60, up); shown(e, up > 0.01 ? 1 : 0) }); shown(heart, between(t, 2.3, 2.7))
    }
  },
  rocket(g) {
    const k = kit(g), streaks = many(7, i => k.path('M0 0V12', 's')), smoke = many(8, i => k.ring(0, 0, 1, 's')), ship = k.group(), w = kit(ship), fire = w.path('', 'f')
    w.path('M-9 12L-17 24V8L-9 0M9 12L17 24V8L9 0', 'b'); w.path('M0 -34C10 -24 11 -8 9 14H-9C-11 -8 -10 -24 0 -34Z', 'b'); w.ring(0, -12, 4.4, 'h')
    return t => {
      const go = between(t, 0.9, 2.2), shake = t < 1.4 ? 0.7 * Math.sin(t * 60) * between(t, 0.5, 0.9) : 0
      placed(ship, 50 + shake, lerp(64, 48, go) + 1.6 * Math.sin(t * 1.8) * go); shown(ship, between(t, 0, 0.3))
      const long = 8 + 14 * between(t, 0.5, 1.4) + 3 * Math.sin(t * 31); fire.setAttribute('d', `M-6 15Q-7 ${15 + long * 0.5} 0 ${15 + long}Q7 ${15 + long * 0.5} 6 15Z`); shown(fire, between(t, 0.5, 0.7))
      streaks.forEach((s, i) => { const p = (t * (0.8 + (i % 3) * 0.3) + i / 7) % 1; placed(s, 8 + (i * 43) % 86, lerp(-14, 104, p)); shown(s, go * 0.9) })
      smoke.forEach((e, i) => { const p = clamp((t - 0.6 - i * 0.07) / 1.7), s = i % 2 ? 1 : -1; e.setAttribute('r', 3 + 8 * p); placed(e, 50 + s * p * (12 + i * 4), 94 - 3 * p); shown(e, t > 0.6 ? (1 - p) * 1.4 : 0) })
    }
  },
  hourglass(g) {
    const k = kit(g), all = k.group(), w = kit(all), top = w.path('', 'f'), low = w.path('', 'f'), stream = w.path('M0 -2V34', 'h'), body = w.path('M-24 -40H24M-24 40H24M-19 -40C-19 -16 -3 -10 -3 0C-3 10 -19 16 -19 40M19 -40C19 -16 3 -10 3 0C3 10 19 16 19 40')
    return t => {
      traced(body, between(t, 0, 0.8)); const c = Math.max(0, t - 0.7) % 6, run = clamp(c / 5.2), turn = c > 5.3 ? 180 * ease((c - 5.3) / 0.7) : 0
      placed(all, 50, 50, turn); const y = lerp(-26, -4, run), half = 16 * Math.sqrt(clamp((-y - 2) / 24)); top.setAttribute('d', `M${-half} ${y}L${half} ${y}C${half * 0.7} ${y * 0.45} 3 -6 0 -1C-3 -6 ${-half * 0.7} ${y * 0.45} ${-half} ${y}Z`)
      const h = 24 * Math.sqrt(run); low.setAttribute('d', `M${-17.6} 38.6Q${-9} ${38.6 - h * 0.3} 0 ${38.6 - h}Q9 ${38.6 - h * 0.3} 17.6 38.6Z`); shown(top, between(t, 0.5, 0.8)); shown(low, t > 0.9 ? 1 : 0); shown(stream, t > 0.8 && run < 0.98 ? 1 : 0)
    }
  },
  iceberg(g) {
    const k = kit(g), deep = k.group(), w = kit(deep), body = w.path('M31 40L24 58L37 84L55 95L74 76L79 55L69 40Z', 'f'), cracks = w.path('M37 84L46 56L31 40M46 56L63 62L74 76M63 62L69 40', 'under'), tip = k.path('M37 38L44 24L52 12L61 26L66 38Z', 'b'), sea = k.path('', 'l'), ship = k.group(), s = kit(ship)
    s.path('M-7 0H7L4.6 4H-4.6ZM0 0V-8L5 -2H0', 'b')
    return t => {
      const bob = 0.8 * Math.sin(t * 1.4); sea.setAttribute('d', 'M4 38' + many(24, i => `L${4 + (i + 1) * 3.84} ${(38 + 0.9 * Math.sin(i * 0.9 + t * 2.2)).toFixed(2)}`).join('')); traced(sea, between(t, 0, 0.7))
      tip.setAttribute('transform', `translate(0 ${lerp(14, 0, between(t, 0.3, 0.9)) + bob})`); shown(tip, between(t, 0.3, 0.6))
      const down = between(t, 1.4, 2.8); deep.setAttribute('transform', `translate(0 ${bob})`); body.style.clipPath = cracks.style.clipPath = `inset(0 0 ${100 - 100 * down}% 0)`; shown(deep, t > 1.4 ? 1 : 0); placed(ship, 14 + 5 * between(t, 0.5, 4), 34.6 + bob * 0.6, 3 * Math.sin(t * 1.9)); shown(ship, between(t, 0.6, 1))
    }
  },
  puzzle(g) {
    const k = kit(g), all = many(4, i => k.path('M0 0H27V9.4A4.4 4.4 0 1 1 27 17.6V27H17.6A4.4 4.4 0 1 0 9.4 27H0Z', i === 2 ? 'f' : 'b')), away = [[-26, -18], [20, -26], [28, 22], [-20, 28]], glow = k.ring(50, 50, 10, 'h')
    return t => {
      all.forEach((e, i) => { const p = between(t, 0.2 + i * 0.32, 1.1 + i * 0.32), out = 1 - p; e.setAttribute('transform', `translate(${away[i][0] * out} ${away[i][1] * out}) rotate(${(i % 2 ? 1 : -1) * 40 * out + i * 90} 50 50) translate(23 23)`); shown(e, between(t, 0.1 + i * 0.32, 0.4 + i * 0.32)) })
      const p = clamp((t - 2.1) / 0.8); glow.setAttribute('r', 30 + 18 * ease(p)); shown(glow, t > 2.1 ? 1 - p : 0)
    }
  },
  bridge(g) {
    const k = kit(g), planks = many(8, i => k.box(-3.2, -1.6, 6.4, 3.2, 0.8, 'b')), arch = k.path('M24 50Q50 84 76 50', 's'), left = k.path('M2 46H24V92H2', 'b'), right = k.path('M98 46H76V92H98', 'b'), hero = k.ring(0, 0, 5, 'f'), flag = k.path('M90 46V28L98 32L90 36', 'h')
    return t => {
      ;[left, right].forEach(e => traced(e, between(t, 0, 0.6))); traced(arch, between(t, 0.4, 1)); traced(flag, between(t, 0.5, 1))
      planks.forEach((e, i) => { const at = 0.8 + i * 0.17; placed(e, 27.3 + i * 6.5, lerp(6, 47.6, landing(t, at, 0.45)), 24 * (1 - clamp((t - at) / 0.35))); shown(e, t > at ? 1 : 0) })
      const x = lerp(12, 86, clamp((t - 1.6) / 2)), sag = x > 24 && x < 76 ? 1.4 * Math.sin((x - 24) / 52 * Math.PI) : 0; placed(hero, x, 41 + sag - Math.abs(2.4 * Math.sin(x * 0.42))); shown(hero, between(t, 0.6, 0.9))
    }
  },
  spread(g) {
    const spots = many(27, i => i ? rounded(50, 50, 15 * Math.ceil(i / 9) + (i % 3) * 1.6, i * 2.4 + Math.ceil(i / 9) * 0.5) : [50, 50]), k = kit(g)
    const wires = spots.flatMap((a, i) => spots.map((b, j) => [Math.hypot(a[0] - b[0], a[1] - b[1]), j]).filter(([d, j]) => j < i).sort((p, q) => p[0] - q[0]).slice(0, 2).map(([, j]) => ({ e: k.path(`M${spots[j].map(v => v.toFixed(1)).join(' ')}L${a.map(v => v.toFixed(1)).join(' ')}`, 's'), far: Math.hypot(a[0] - 50, a[1] - 50) })))
    const dots = spots.map(([x, y], i) => ({ off: k.ring(x, y, 2.6, 'b'), on: k.ring(x, y, i ? 3 : 5, 'f'), far: Math.hypot(x - 50, y - 50), i }))
    return t => {
      wires.forEach(({ e, far }) => traced(e, between(t, 0.3 + far * 0.012, 0.9 + far * 0.012)))
      dots.forEach(({ off, on, far, i }) => { shown(off, between(t, far * 0.012, 0.3 + far * 0.012)); const p = clamp((t - 0.7 - far * 0.055) / 0.35); on.setAttribute('r', (i ? 3 : 5) * p * (1 + 0.5 * Math.sin(p * Math.PI)) + 0.3 * Math.sin(t * 3 + i) * p) })
    }
  },
  fork(g) {
    const k = kit(g), stem = k.path('M50 96V62'), left = k.path('M50 62C50 42 22 46 22 20', 's'), right = k.path('M50 62C50 42 78 46 78 20', 's'), chosen = k.path('M50 62C50 42 78 46 78 20', 'h'), ends = [k.ring(22, 13, 6.4, 's'), k.ring(78, 13, 6.4, 'h')], tick = k.path('M75 13L77.4 15.6L81.4 10.6', 'h'), hero = k.ring(0, 0, 4.4, 'f')
    return t => {
      traced(stem, between(t, 0, 0.4)); traced(left, between(t, 0.3, 0.9)); traced(right, between(t, 0.3, 0.9)); ends.forEach(e => traced(e, between(t, 0.7, 1.1)))
      const up = between(t, 0.5, 1.3), doubt = t > 1.3 && t < 2.3 ? Math.sin((t - 1.3) * Math.PI * 2) * 4 : 0, go = between(t, 2.3, 3.2)
      if (go > 0) { const p = chosen.getPointAtLength(chosen.getTotalLength() * go); placed(hero, p.x, p.y) } else placed(hero, 50 + doubt, lerp(96, 62, up))
      traced(chosen, go); shown(hero, go < 0.99 ? between(t, 0.4, 0.6) : 1 - between(t, 3.15, 3.3)); traced(tick, between(t, 3.2, 3.6))
    }
  },
  lock(g) {
    const k = kit(g), waves = many(3, () => k.ring(50, 62, 20, 'h')), arm = k.path('M35 52V36A15 15 0 0 1 65 36V52'), body = k.box(26, 48, 48, 40, 7, 'b'), eye = k.ring(50, 65, 4.6, 'f'), slot = k.path('M50 68V76', 'h')
    return t => {
      traced(arm, between(t, 0, 0.6)); shown(body, between(t, 0.2, 0.5)); shown(eye, between(t, 0.5, 0.8)); traced(slot, between(t, 0.6, 0.9))
      const shut = landing(t, 1.1, 0.35), knock = t > 1.4 ? Math.sin((t - 1.4) * 40) * Math.exp(-(t - 1.4) * 8) * 1.4 : 0; arm.setAttribute('transform', `translate(0 ${lerp(-10, 0, shut)})`); body.setAttribute('transform', `translate(0 ${knock})`)
      waves.forEach((e, i) => { const p = clamp((t - 1.5 - i * 0.22) / 1.2) || (t > 4 ? ((t - 4) * 0.35 + i / 3) % 1 : 0); e.setAttribute('r', 28 + 20 * p); shown(e, p > 0 ? (1 - p) * 0.8 : 0) })
    }
  },
  idea(g) {
    const mess = many(150, i => { const a = i * 0.19; return `${i ? 'L' : 'M'}${(50 + 19 * Math.sin(a * 1.7) * Math.cos(a * 0.31)).toFixed(1)} ${(40 + 17 * Math.sin(a * 2.3 + 0.6)).toFixed(1)}` }).join('')
    const k = kit(g), light = k.path('M50 14C33 14 24 27 24 40C24 54 36 58 38 70H62C64 58 76 54 76 40C76 27 67 14 50 14Z', 'f'), knot = k.path(mess, 's'), bulb = k.path('M38 70C36 58 24 54 24 40C24 27 33 14 50 14C67 14 76 27 76 40C76 54 64 58 62 70'), base = k.path('M38 70H62M40 77H60M43 84H57'), wire = k.path('M42 68L45 46L50 52L55 46L58 68', 'under')
    const rays = many(9, i => { const q = Math.PI + (i * Math.PI) / 8; return k.path(`M${rounded(50, 40, 33, q).join(' ')}L${rounded(50, 40, 41, q).join(' ')}`, 'h') })
    return t => {
      traced(knot, between(t, 0, 1.3)); shown(knot, t < 1.7 ? 1 : 1 - between(t, 1.7, 2)); traced(bulb, between(t, 0.7, 1.6)); traced(base, between(t, 1.3, 1.8)); const on = t < 1.9 ? 0 : t < 2 ? 0.6 : t < 2.08 ? 0.15 : 1
      shown(light, on * (0.92 + 0.08 * Math.sin(t * 3))); shown(wire, on); rays.forEach((r, i) => traced(r, between(t, 2.05 + i * 0.03, 2.4 + i * 0.03) * (0.8 + 0.2 * Math.sin(t * 3 + i))))
    }
  },
  target(g) {
    const k = kit(g), rings = [36, 26, 16].map((r, i) => k.ring(46, 54, r, i === 2 ? 's' : 'l')), eye = k.ring(46, 54, 6, 'f'), hit = k.ring(46, 54, 6, 'h'), arrow = k.group(), w = kit(arrow)
    w.path('M0 0H46M36 0L42 -6H50L46 0L50 6H42Z', 'l'); w.path('M0 0L6 -3V3Z', 'i')
    return t => {
      rings.forEach((r, i) => traced(r, between(t, i * 0.12, 0.6 + i * 0.12))); shown(eye, between(t, 0.4, 0.7)); const p = clamp((t - 1) / 0.22), after = Math.max(0, t - 1.22)
      placed(arrow, lerp(110, 46, p), lerp(-10, 54, p), -45 + (after ? 7 * Math.sin(after * 34) * Math.exp(-after * 5) : 0)); shown(arrow, p > 0 ? 1 : 0); const q = clamp(after / 0.7); hit.setAttribute('r', 6 + 40 * ease(q)); shown(hit, after ? 1 - q : 0)
    }
  },
  drain(g) { return battery(g, false) },
  charge(g) { return battery(g, true) },
  magnet(g) {
    const k = kit(g), field = many(3, i => k.path(`M${36 - i * 3} 56C${30 - i * 9} ${30 - i * 8} ${70 + i * 9} ${30 - i * 8} ${64 + i * 3} 56`, 's')), body = k.path('M28 58V72A22 22 0 0 0 72 72V58H58V72A8 8 0 0 1 42 72V58Z', 'b'), tips = k.path('M28 58H42V66H28ZM58 58H72V66H58Z', 'f')
    const people = many(9, i => { const e = k.group(), w = kit(e); w.ring(0, -4, 2.6, i % 3 ? 'i' : 'f'); w.path('M-4.4 4.4A4.4 4.4 0 0 1 4.4 4.4Z', i % 3 ? 'i' : 'f'); return { e, from: rounded(50, 30, 62, Math.PI + 0.35 + i * 0.3), to: [(i % 2 ? 65 : 35) + (i % 3 - 1) * 5.6, 48 - Math.floor(i / 3) * 10], i } })
    return t => {
      shown(body, between(t, 0, 0.4)); shown(tips, between(t, 0.2, 0.6)); field.forEach((f, i) => { traced(f, between(t, 0.4 + i * 0.12, 1 + i * 0.12)); f.style.strokeOpacity = 0.55 + 0.45 * Math.sin(t * 4 - i) })
      people.forEach(({ e, from, to, i }) => { const p = clamp((t - 0.9 - i * 0.2) / 0.8), q = p * p * (3 - 2 * p); placed(e, lerp(from[0], to[0], q) + 3 * Math.sin(t * 6 + i) * p * (1 - p), lerp(from[1], to[1], q) + 0.5 * Math.sin(t * 2 + i) * q, 14 * Math.sin(t * 7 + i) * (1 - q)); shown(e, p > 0 ? 1 : 0) })
    }
  },
  chat(g) {
    const k = kit(g), say = (x, y, w, h, mine) => { const e = k.group(), q = kit(e); q.path(mine ? `M5 0H${w - 5}Q${w} 0 ${w} 5V${h + 5}L${w - 6} ${h}H5Q0 ${h} 0 ${h - 5}V5Q0 0 5 0Z` : `M5 0H${w - 5}Q${w} 0 ${w} 5V${h - 5}Q${w} ${h} ${w - 5} ${h}H6L0 ${h + 5}V5Q0 0 5 0Z`, mine ? 'f' : 'b'); return { e, x, y, w, h, mine } }
    const all = [say(8, 10, 52, 17, false), say(38, 34, 54, 17, true), say(8, 58, 40, 17, false)], lines = all.slice(0, 2).map(({ e, w, mine }) => kit(e).path(`M7 6H${w - 12}M7 11H${w - 24}`, mine ? 'under' : 's')), dots = many(3, i => shape(all[2].e, 'circle', { cx: 13 + i * 7, r: 2.1 }, 'f'))
    return t => { all.forEach(({ e, x, y, w, mine }, i) => { const p = between(t, 0.2 + i * 0.8, 0.6 + i * 0.8); placed(e, x + (mine ? w * (1 - p) * 0.3 : 0), y + 8 * (1 - p)); shown(e, p) }); lines.forEach((l, i) => traced(l, between(t, 0.5 + i * 0.8, 1.1 + i * 0.8))); dots.forEach((d, i) => d.setAttribute('cy', 8.5 - 2.6 * Math.max(0, Math.sin(t * 6 - i * 0.8)))) }
  },
  receipt(g) {
    const k = kit(g), paper = k.group(), w = kit(paper); w.path('M0 0H44V74L38.5 70L33 74L27.5 70L22 74L16.5 70L11 74L5.5 70L0 74Z', 'b')
    const rows = many(5, i => w.path(`M6 ${14 + i * 8}H${24 - (i * 5) % 9}M32 ${14 + i * 8}H38`, 's')), sum = w.path('M6 58H18M27 58H38', 'h'), slot = k.group(), s = kit(slot); s.box(16, 6, 68, 13, 5, 'b'); s.path('M24 14H76', 'l'); const lamp = s.ring(76, 10, 1.4, 'f')
    paper.style.clipPath = 'inset(0)'
    return t => { shown(slot, between(t, 0, 0.3)); const p = clamp((t - 0.4) / 2.2), jerk = (Math.floor(p * 9) + ease((p * 9) % 1)) / 9, y = lerp(-60, 14, Math.min(1, jerk)); placed(paper, 28, y); paper.style.clipPath = `inset(${Math.max(0, 14 - y)}px -4px -8px -4px)`; shown(paper, t > 0.4 ? 1 : 0); rows.forEach(r => shown(r, 1)); sum.style.strokeWidth = 1.9 + 1.3 * between(t, 2.7, 3) ; shown(lamp, p < 1 ? 0.5 + 0.5 * Math.sign(Math.sin(t * 16)) : 1) }
  },
  rise(g) {
    const points = [[14, 80], [27, 68], [38, 73], [52, 52], [63, 58], [76, 34], [90, 16]], d = 'M' + points.map(p => p.join(' ')).join('L'), k = kit(g), axes = k.path('M8 8V90H96', 's'), under = k.path(d + 'L90 90L14 90Z', 'f'), line = k.path(d, 'h'), head = k.ring(0, 0, 3.8, 'f'), tip = k.path('M-7 1L0 -6L7 1', 'h'), bars = points.slice(1, 6).map(([x, y]) => k.path(`M${x} 90V${y + 6}`, 's'))
    return t => {
      traced(axes, between(t, 0, 0.6)); const p = between(t, 0.6, 2.6); traced(line, p); const at = line.getPointAtLength(line.getTotalLength() * p); placed(head, at.x, at.y); head.setAttribute('r', 3.8 + 0.8 * Math.sin(t * 4)); shown(head, p > 0 ? 1 : 0); shown(under, 0.2 * between(t, 2.2, 3)); bars.forEach((b, i) => traced(b, between(t, 0.9 + i * 0.25, 1.4 + i * 0.25)))
      placed(tip, 90, 14 - 1.6 * Math.sin(t * 3), 22); shown(tip, between(t, 2.5, 2.8))
    }
  },
  clock(g) {
    const k = kit(g), sweep = k.path('', 'f'), face = k.ring(50, 50, 38), ticks = many(12, i => k.path(`M${rounded(50, 50, 33, i * Math.PI / 6).join(' ')}L${rounded(50, 50, i % 3 ? 35 : 29, i * Math.PI / 6).join(' ')}`, 's')), hour = k.path('M50 50V31'), minute = k.path('M50 50V20', 'h'), pin = k.ring(50, 50, 2.6, 'i')
    return t => {
      traced(face, between(t, 0, 0.8)); ticks.forEach((e, i) => traced(e, between(t, 0.3 + i * 0.03, 0.6 + i * 0.03))); const run = Math.max(0, t - 0.8) * 118, a = (run % 360) * Math.PI / 180, [x, y] = rounded(50, 50, 32, a - Math.PI / 2)
      sweep.setAttribute('d', `M50 50V18A32 32 0 ${a > Math.PI ? 1 : 0} 1 ${x.toFixed(2)} ${y.toFixed(2)}Z`); shown(sweep, 0.24 * between(t, 0.8, 1)); minute.setAttribute('transform', `rotate(${run} 50 50)`); hour.setAttribute('transform', `rotate(${50 + run / 12} 50 50)`); [hour, minute].forEach(e => shown(e, between(t, 0.5, 0.8))); shown(pin, between(t, 0.5, 0.8))
    }
  },
  belt(g) {
    const k = kit(g), boxes = many(5, () => { const e = k.group(), w = kit(e); return { e, plain: w.path('M-8 -16H8V0H-8Z', 'b'), done: w.path('M-8 -16H8V0H-8Z', 'f'), tape: w.path('M0 -16V-10', 's') } }), press = k.group(), p = kit(press); p.path('M0 -50V-6', 'l'); p.box(-11, -7, 22, 7, 2, 'i')
    const band = k.path('M10 74H90A6 6 0 0 1 90 86H10A6 6 0 0 1 10 74Z', 'b'), wheels = many(6, i => { const e = k.group(), w = kit(e); w.ring(0, 0, 3.4, 's'); w.path('M0 -3.4V0', 's'); return e })
    return t => {
      shown(band, between(t, 0, 0.4)); const beat = 1.15, run = Math.max(0, t - 0.5) / beat, n = Math.floor(run), f = run - n, step = n + ease(clamp((f - 0.42) / 0.58)); wheels.forEach((w, i) => { placed(w, 14 + i * 14.4, 80, step * 360 * 0.9); shown(w, between(t, 0.2, 0.5)) })
      boxes.forEach(({ e, done }, i) => { const x = ((step + i) % 5) * 26 - 2; placed(e, x, 74); shown(e, between(t, 0.2, 0.5) * clamp((x - 6) / 8) * clamp((96 - x) / 8)); shown(done, x > 50.5 || (x > 49 && f > 0.2) ? 1 : 0) })
      const down = f < 0.2 ? ease(f / 0.2) : 1 - ease((f - 0.2) / 0.2); placed(press, 50, lerp(38, 57, t > 0.5 ? clamp(down) : 0)); shown(press, between(t, 0.1, 0.4))
    }
  },
  eye(g) {
    const k = kit(g), white = k.path('', 'b'), iris = k.group(), w = kit(iris); w.ring(0, 0, 13, 'f'); w.ring(0, 0, 5.4, 'under fillbg'); w.ring(-4, -4.6, 2.2, 'i'); const lids = k.path('', 'l'), lashes = many(5, i => k.path(`M${rounded(50, 66, 41, -Math.PI / 2 + (i - 2) * 0.32).join(' ')}L${rounded(50, 66, 49, -Math.PI / 2 + (i - 2) * 0.32).join(' ')}`, 's')), hole = shape(g, 'clipPath', { id: 'act-eye' }), cut = shape(hole, 'path')
    iris.parentNode.insertBefore(shape(g, 'g', { 'clip-path': 'url(#act-eye)' }), lids).append(iris)
    return t => {
      const blink = t > 2 ? Math.pow(Math.abs(Math.cos((((t - 2) % 3.2) / 3.2) * Math.PI)), 60) : 0, open = between(t, 0.2, 1) * (1 - blink), h = 27 * open, d = `M8 50Q50 ${50 - h * 2} 92 50Q50 ${50 + h * 1.7} 8 50Z`; [white, lids, cut].forEach(e => e.setAttribute('d', d)); shown(lids, between(t, 0, 0.3))
      const look = Math.sin(Math.max(0, t - 1) * 1.3), far = Math.sign(look) * Math.pow(Math.abs(look), 0.35); placed(iris, 50 + 13 * far * between(t, 1, 1.4), 49); lashes.forEach((e, i) => traced(e, open > 0.6 ? between(t, 0.8 + i * 0.05, 1.1 + i * 0.05) : 0))
    }
  },
  pulse(g) {
    const beat = x => { const p = ((x % 34) + 34) % 34; return p > 12 && p < 15 ? -(p - 12) * 2 : p >= 15 && p < 18 ? -6 + (p - 15) * 10 : p >= 18 && p < 21 ? 24 - (p - 18) * 17 : p >= 21 && p < 24 ? -27 + (p - 21) * 10 : p >= 24 && p < 27 ? 3 - (p - 24) : 0 }
    const k = kit(g), old = k.path('', 's'), line = k.path('', 'h'), head = k.ring(0, 0, 2.8, 'f'), heart = k.path('M0 9C-14 0 -11 -11 -4.6 -11C-2 -11 0 -9 0 -7C0 -9 2 -11 4.6 -11C11 -11 14 0 0 9Z', 'f')
    return t => {
      const now = 4 + Math.max(0, t - 0.2) * 42, x = 4 + (now - 4) % 92, lap = Math.floor((now - 4) / 92), track = (from, to) => { let d = ''; for (let q = from; q <= to; q += 0.75) d += (d ? 'L' : 'M') + q.toFixed(2) + ' ' + (68 + beat(q)).toFixed(2); return d }
      line.setAttribute('d', track(4, x) || 'M0 0'); old.setAttribute('d', lap ? track(x + 7, 96) || 'M0 0' : 'M0 0'); shown(old, 0.6); placed(head, x, 68 + beat(x)); const p = (now % 34) / 34; placed(heart, 50, 26, 0, 1.25 * (1 + 0.14 * Math.exp(-p * 6))); shown(heart, between(t, 0, 0.4))
    }
  },
  city(g) {
    const k = kit(g), sun = k.ring(72, 26, 11, 'f'), ground = k.path('M4 92H96', 'l'), all = [[8, 12, 30], [21, 14, 52], [36, 11, 38], [48, 16, 66], [65, 12, 44], [78, 14, 56]].map(([x, w, h], i) => { const e = k.group(), q = kit(e); q.path(`M0 0V${-h}H${w}V0`, 'b'); const lights = []; for (let y = 7; y < h - 4; y += 7) for (let c = 0; c < 2; c++) lights.push({ e: q.box(w * (0.2 + 0.36 * c), -h + y - 1.6, w * 0.22, 3.2, 0.4, 'f'), n: i * 5 + lights.length * 3 }); return { e, x, h, i, lights } })
    return t => { traced(ground, between(t, 0, 0.5)); shown(sun, between(t, 0.6, 1.2)); sun.setAttribute('cy', lerp(56, 20, between(t, 0.5, 2.6))); all.forEach(({ e, x, h, i, lights }) => { const up = between(t, 0.3 + i * 0.16, 1.1 + i * 0.16); e.setAttribute('transform', `translate(${x} ${92 + h * (1 - up)})`); e.style.clipPath = `inset(-4px -2px ${h * (1 - up)}px -2px)`; lights.forEach(l => shown(l.e, t > 1.4 + (l.n % 11) * 0.12 ? 0.55 + 0.45 * Math.sign(Math.sin(t * 0.7 + l.n)) : 0)) }) }
  },
  route(g) {
    const k = kit(g), map = k.path('M8 26L34 16L64 26L92 16V80L64 90L34 80L8 90Z', 'b'), folds = k.path('M34 16V80M64 26V90', 's'), way = k.path('M20 74C34 78 30 52 46 54C62 56 54 34 74 36', 's'), done = k.path('M20 74C34 78 30 52 46 54C62 56 54 34 74 36', 'h'), start = k.ring(20, 74, 3, 'i'), pin = k.group(), w = kit(pin); w.path('M0 0C-9 -11 -11 -14 -11 -19A11 11 0 0 1 11 -19C11 -14 9 -11 0 0Z', 'f'); w.ring(0, -19, 4, 'under fillbg'); const wave = shape(g, 'ellipse', { cx: 74, cy: 36, rx: 4, ry: 2 }, 'h'), hero = k.ring(0, 0, 3.2, 'f')
    way.style.strokeDasharray = '2 3'
    return t => {
      shown(map, between(t, 0, 0.5)); traced(folds, between(t, 0.3, 0.8)); shown(way, 0.8 * between(t, 0.6, 1)); shown(start, between(t, 0.5, 0.7)); const p = between(t, 1, 3.2); traced(done, p); const at = done.getPointAtLength(done.getTotalLength() * p); placed(hero, at.x, at.y); shown(hero, p > 0 && p < 0.995 ? 1 : 0)
      placed(pin, 74, lerp(-14, 36, landing(t, 0.5, 0.5)) - Math.max(0, 1.6 * Math.sin((t - 3) * 3)) * (t > 3 ? 1 : 0)); shown(pin, t > 0.5 ? 1 : 0); const q = clamp((t - 0.85) / 0.7); wave.setAttribute('rx', 4 + 14 * q); wave.setAttribute('ry', 2 + 6 * q); shown(wave, t > 0.85 ? 1 - q : 0)
    }
  },
  crowd(g) {
    const k = kit(g), all = many(18, i => { const row = Math.floor(i / 6), e = k.group(), w = kit(e), hot = i === 9, cls = hot ? 'f' : 'b'; w.path('M-7 13V8A7 7 0 0 1 7 8V13Z', cls); w.ring(0, -4.6, 4.8, cls); return { e, x: 12 + (i % 6) * 14 + (row % 2) * 6, y: 28 + row * 24, i, hot } })
    return t => all.forEach(({ e, x, y, i, hot }) => { const p = between(t, 0.1 + ((i * 7) % 18) * 0.05, 0.5 + ((i * 7) % 18) * 0.05), up = hot ? between(t, 1.5, 2) : 0; placed(e, x, y + 10 * (1 - p) - 9 * up - (hot ? Math.abs(3 * Math.sin((t - 2) * 4)) * (t > 2 && t < 3.6 ? 1 : 0) : 0) + 0.5 * Math.sin(t * 1.6 + i * 2)); shown(e, p * (hot || t < 1.5 ? 1 : 1 - 0.45 * between(t, 1.5, 2))) })
  },
  wall(g) {
    const k = kit(g), light = k.ring(50, 50, 24, 'f'), bricks = []; for (let r = 0; r < 7; r++) for (let c = 0; c < 6; c++) { const x = c * 18 - 9 + (r % 2) * 9, y = 12 + r * 11; if (x > -1 && x < 84) bricks.push({ e: k.box(-8.4, -5, 16.8, 10, 1, 'b'), x: x + 8.4, y: y + 5, z: ((r * 13 + c * 29) % 10) / 10 }) }
    const ball = k.ring(0, 0, 8, 'i')
    return t => {
      const hit = 1.25, after = Math.max(0, t - hit); shown(light, after ? between(after, 0, 0.5) * (0.9 + 0.1 * Math.sin(t * 3)) : 0); const p = clamp((t - 0.7) / (hit - 0.7)); placed(ball, 50, 50, 0, after ? Math.max(0, 1 - after * 2.4) : lerp(3.4, 1, p * p)); shown(ball, t > 0.7 && after < 0.42 ? 1 : 0)
      bricks.forEach(({ e, x, y, z }, i) => { const far = Math.hypot(x - 50, (y - 50) * 1.15), loose = far < 25 + z * 4, dx = x - 50, dy = y - 50, k2 = loose ? after : 0; placed(e, x + dx * k2 * 2.2, y + (dy - 12) * k2 * 1.6 + 70 * k2 * k2, (z - 0.5) * 420 * k2); shown(e, between(t, (i % 11) * 0.03, 0.3 + (i % 11) * 0.03) * (loose ? 1 - between(after, 0.5, 1.1) : 1)) })
    }
  },
  coins(g) {
    const k = kit(g), ground = k.path('M8 92H92', 's'), all = [[24, 4], [50, 7], [76, 11]].flatMap(([x, n], s) => many(n, i => { const e = k.group(), w = kit(e), top = i === n - 1; w.path('M-11 0V4A11 3.6 0 0 0 11 4V0', s === 2 ? 'f' : 'b'); shape(e, 'ellipse', { rx: 11, ry: 3.6 }, s === 2 ? 'f edge' : 'b'); return { e, x, y: 86 - i * 6, at: 0.3 + s * 0.35 + i * 0.13, top } })), shine = k.path('M76 10V2M66 14L60 8M86 14L92 8', 'h')
    return t => { traced(ground, between(t, 0, 0.4)); all.forEach(({ e, x, y, at }, i) => { placed(e, x + 0.7 * Math.sin(i * 2.3), lerp(-10, y, landing(t, at, 0.4))); shown(e, t > at ? 1 : 0) }); traced(shine, between(t, 2.7, 3.1) * (0.85 + 0.15 * Math.sin(t * 4))) }
  },
  robot(g) {
    const k = kit(g), wires = ['M26 40H12V22', 'M26 54H8V78', 'M74 40H88V22', 'M74 54H92V78', 'M40 74V90H22', 'M60 74V90H78'].map(d => k.path(d, 's')), ends = [[12, 19], [8, 81], [88, 19], [92, 81], [19, 90], [81, 90]].map(([x, y]) => k.ring(x, y, 2.8, 'f')), head = k.box(26, 26, 48, 48, 11, 'b'), horn = k.path('M50 26V14'), lamp = k.ring(50, 11, 3.2, 'f'), eyes = many(2, i => k.box(-4.4, -5.6, 8.8, 11.2, 4.4, 'f')), mouth = k.path('M40 62H60', 'h')
    return t => {
      traced(head, between(t, 0, 0.7)); head.style.fillOpacity = between(t, 0.2, 0.7); traced(horn, between(t, 0.4, 0.7)); shown(lamp, t > 0.6 ? 0.55 + 0.45 * Math.sin(t * 5) : 0); wires.forEach((w, i) => traced(w, between(t, 0.7 + i * 0.1, 1.2 + i * 0.1))); ends.forEach((e, i) => { shown(e, between(t, 1.1 + i * 0.1, 1.3 + i * 0.1)); e.setAttribute('r', 2.6 + 0.9 * Math.sin(t * 3 + i * 1.7)) })
      const blink = 1 - 0.92 * Math.pow(Math.abs(Math.cos((((t + 0.9) % 2.8) / 2.8) * Math.PI)), 70), look = 2.4 * Math.sin(t * 1.2); eyes.forEach((e, i) => { e.setAttribute('transform', `translate(${41 + i * 18 + look} 46) scale(1 ${blink * between(t, 0.6, 0.9)})`) }); const w = 1.6 + 1.6 * Math.abs(Math.sin(t * 7)) * (t > 1 ? 1 : 0); mouth.setAttribute('d', `M41 62Q50 ${62 + w * 2} 59 62`); traced(mouth, between(t, 0.7, 1))
    }
  },
  book(g) {
    const k = kit(g), cover = k.path('M50 34C40 26 20 26 8 32V84C20 78 40 78 50 86C60 78 80 78 92 84V32C80 26 60 26 50 34Z', 'b'), spine = k.path('M50 34V86'), left = many(4, i => k.path(`M16 ${42 + i * 9}Q30 ${37 + i * 9} 43 ${43 + i * 9}`, 's')), right = many(4, i => k.path(`M57 ${43 + i * 9}Q70 ${37 + i * 9} 84 ${42 + i * 9}`, i === 1 ? 'h' : 's')), leaves = many(2, () => k.path('', 'b')), sparks = many(5, i => k.ring(0, 0, 1.6 + (i % 2) * 0.8, 'f'))
    return t => {
      traced(cover, between(t, 0, 0.8)); cover.style.fillOpacity = between(t, 0.4, 0.8); traced(spine, between(t, 0.4, 0.8)); [left, right].forEach((side, s) => side.forEach((l, i) => traced(l, between(t, 0.8 + s * 0.3 + i * 0.12, 1.3 + s * 0.3 + i * 0.12))))
      leaves.forEach((e, i) => { const p = clamp(((Math.max(0, t - 1.8 - i * 0.55)) % 3.4) / 1.1), a = Math.PI * (p * p * (3 - 2 * p)), x = 42 * Math.cos(a), lift = 20 * Math.sin(a); e.setAttribute('d', `M50 34Q${50 + x * 0.5} ${26 - lift} ${50 + x} ${32 - lift}V${84 - lift}Q${50 + x * 0.5} ${78 - lift} 50 86Z`); shown(e, p > 0 && p < 1 ? 1 : 0) })
      sparks.forEach((e, i) => { const p = (t * 0.4 + i / 5) % 1; placed(e, 50 + (i - 2) * 9 + 2 * Math.sin(t * 2 + i), 26 - 22 * p); shown(e, t > 1.6 ? Math.sin(p * Math.PI) : 0) })
    }
  },
  win(g) {
    const k = kit(g), bits = many(16, i => ({ e: k.box(-1.6, -0.9, 3.2, 1.8, 0.3, i % 3 ? 'f' : 'q'), x: 6 + (i * 53) % 88, v: 0.16 + (i % 4) * 0.05, i })), ears = k.path('M30 26H18C18 42 26 48 34 48M70 26H82C82 42 74 48 66 48'), cup = k.path('M30 18H70V36C70 52 62 60 50 60C38 60 30 52 30 36Z', 'b'), foot = k.path('M50 60V76M36 84H64M40 76H60'), star = k.path('M0 -10L2.9 -3.6L9.8 -2.9L4.6 1.7L6.2 8.6L0 5L-6.2 8.6L-4.6 1.7L-9.8 -2.9L-2.9 -3.6Z', 'f')
    return t => { ;[cup, ears, foot].forEach((e, i) => traced(e, between(t, i * 0.25, 0.8 + i * 0.25))); cup.style.fillOpacity = between(t, 0.4, 0.8); const p = between(t, 1.2, 1.7); placed(star, 50, 38, 72 * (1 - p) + 5 * Math.sin(t * 2), p); shown(star, p > 0 ? 1 : 0); bits.forEach(({ e, x, v, i }) => { const q = ((t - 1.4) * v + ((i * 7) % 16) / 16) % 1; placed(e, x + 4 * Math.sin(t * 1.6 + i), -4 + 108 * q, t * 130 + i * 40); shown(e, t > 1.4 ? between(t, 1.4, 1.9) * (1 - Math.pow(q, 6)) : 0) }) }
  },
}
/** A living picture on the page; it begins at `at` seconds. */
function act(name, at, box = el('div', 'act')) {
  if (!Object.hasOwn(acts, name)) return null
  const svg = shape(box, 'svg', { viewBox: '-4 -4 108 108' }), run = acts[name](shape(svg, 'g'))
  box.classList.add('act'); moving.push(t => run(Math.max(0, t - at))); lively.push(1)
  return box
}
