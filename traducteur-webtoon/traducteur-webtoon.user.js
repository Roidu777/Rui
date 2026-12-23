// ==UserScript==
// @name         Traducteur webtoon
// @description  Traduit les bulles en français pendant que tu fais défiler un chapitre sur vortexscans.org
// @version      1.0.0
// @match        *://vortexscans.org/*
// @run-at       document-idle
// @inject-into  content
// @noframes
// @grant        GM.getValue
// @grant        GM.setValue
// @grant        GM.deleteValue
// @grant        GM.listValues
// @grant        GM.xmlHttpRequest
// ==/UserScript==

(function () {
  'use strict';

  /* ======================================================================
   * 1. MOTEUR — fonctions pures (testées par dev/test.js)
   *
   * Un chapitre est une longue bande découpée en images de 5000 px, parfois en
   * plein milieu d'une bulle. On la redécoupe en « tuiles » : dans une zone vide
   * quand il y en a une, sinon avec un recouvrement. Coordonnées : pixels de
   * l'image ramenée à sa largeur de travail.
   * ==================================================================== */

  const TILE = 1600;        // hauteur utile visée pour une tuile
  const TILE_MAX = 2000;    // hauteur utile maximale, recouvrement non compris
  const EDGE = 900;         // première et dernière coupe : à moins de 900 px du bord de l'image
  const OVERLAP = 240;      // débord de chaque côté d'une coupe faite en plein dessin
  const QUIET_RUN = 36;     // une ligne de texte n'est jamais « calme » sur 36 px de suite
  const SQUEEZE = 90;       // au-delà, une bande vide est réduite à 40 px avant l'envoi

  const clamp = (v, lo, hi) => (v < lo ? lo : v > hi ? hi : v);

  /** Pour chaque ligne : nombre de pixels qui changent nettement avec la ligne suivante. */
  function rowActivity(px, w, h) {
    const act = new Uint16Array(h), T = 16, stride = w * 4;
    for (let y = 0; y < h - 1; y++) {
      let n = 0;
      for (let i = y * stride, end = i + stride; i < end; i += 4) {
        const r = px[i] - px[i + stride], g = px[i + 1] - px[i + stride + 1], b = px[i + 2] - px[i + stride + 2];
        if (r > T || r < -T || g > T || g < -T || b > T || b < -T) n++;
      }
      act[y] = n;
    }
    if (h > 1) act[h - 1] = act[h - 2];
    return act;
  }

  /** Découpe d'une image : bandes calmes [début, fin[ et coupes {y, safe}. */
  function planImage(act, h) {
    const bands = [];
    for (let y = 0, s = -1; y <= h; y++) {
      const calm = y < h && act[y] <= 3;
      if (calm && s < 0) s = y;
      else if (!calm && s >= 0) { if (y - s >= QUIET_RUN) bands.push([s, y]); s = -1; }
    }
    // useful[y] : hauteur réellement envoyée au-dessus de y, bandes vides réduites
    const useful = new Float64Array(h + 1), load = new Float64Array(h + 1);
    for (let y = 0, b = 0; y < h; y++) {
      while (b < bands.length && y >= bands[b][1]) b++;
      const g = bands[b];
      const dropped = g && g[1] - g[0] > SQUEEZE && y >= g[0] + 20 && y < g[1] - 20;
      useful[y + 1] = useful[y] + (dropped ? 0 : 1);
      load[y + 1] = load[y] + act[y];
    }
    const rowAt = u => { let lo = 0, hi = h; while (lo < hi) { const m = (lo + hi) >> 1; if (useful[m] < u) lo = m + 1; else hi = m; } return lo; };

    const cut = (lo, hi, want, forcedLo = lo, forcedHi = hi) => {
      let best = null;
      for (const [s, e] of bands) {
        const a = Math.max(lo, s + 10), z = Math.min(hi, e - 10);
        if (a > z) continue;
        const y = Math.round(clamp((s + e) / 2, a, z)), score = Math.abs(y - want) - Math.min(e - s, 200);
        if (!best || score < best.score) best = { y, safe: true, score };
      }
      if (!best) for (let y = Math.round(forcedLo); y <= forcedHi; y += 4) {
        const a = Math.max(0, y - 30), z = Math.min(h, y + 30);
        const score = (load[z] - load[a]) / (z - a) + Math.abs(y - want) * 0.03;
        if (!best || score < best.score) best = { y, safe: false, score };
      }
      return { y: best.y, safe: best.safe };
    };

    if (h <= 1800) return { h, bands, cuts: [cut(h * 0.1, h * 0.9, h / 2)] };
    const first = cut(0, EDGE, 300, OVERLAP), last = cut(h - EDGE, h, h - 300, h - EDGE, h - OVERLAP);
    const cuts = [first];
    for (let pos = first.y; ;) {
      const u = useful[pos], left = useful[last.y] - u;
      if (left <= TILE_MAX) break;
      const c = cut(rowAt(u + 700), rowAt(u + TILE_MAX), rowAt(u + left / Math.ceil(left / TILE)));
      if (c.y <= pos) break;
      cuts.push(c); pos = c.y;
    }
    cuts.push(last);
    return { h, bands, cuts };
  }

  const START = { y: 0, safe: true };
  function makePart(plan, k, a, b) {
    return {
      k, y0: a.y, y1: b.y,
      e0: a.safe ? a.y : Math.max(0, a.y - OVERLAP),
      e1: b.safe ? b.y : Math.min(plan.h, b.y + OVERLAP),
    };
  }

  /** Assemble des morceaux d'images en une tuile. Renvoie null s'il n'y a rien à lire dedans. */
  function makeTile(id, parts, plans) {
    const segs = [];
    let ty = 0, busy = 0;
    const push = (k, a, b) => { if (b > a) { segs.push({ k, sy: a, h: b - a, ty }); ty += b - a; } };
    for (const p of parts) {
      let y = p.e0;
      busy += p.e1 - p.e0;
      for (const [s, e] of plans[p.k].bands) {
        const a = Math.max(s, p.e0), z = Math.min(e, p.e1);
        if (z <= a) continue;
        busy -= z - a;
        if (z - a > SQUEEZE) { push(p.k, y, a + 20); y = z - 20; }
      }
      push(p.k, y, p.e1);
    }
    return busy < 10 ? null : { id, parts, segs, h: ty };
  }

  /** Tuiles entièrement contenues dans l'image k. */
  function innerTiles(plans, k) {
    const { cuts } = plans[k], out = [];
    for (let i = 0; i + 1 < cuts.length; i++) {
      out.push(makeTile(`${k}.${i}`, [makePart(plans[k], k, cuts[i], cuts[i + 1])], plans));
    }
    return out.filter(Boolean);
  }

  /** Tuile à cheval entre l'image k et la suivante (k = -1 : début du chapitre). */
  function jointTile(plans, k) {
    const parts = [], up = plans[k], down = plans[k + 1];
    if (up) parts.push(makePart(up, k, up.cuts[up.cuts.length - 1], { y: up.h, safe: true }));
    if (down) parts.push(makePart(down, k + 1, START, down.cuts[0]));
    return makeTile(down ? `${k}+` : `${k}.fin`, parts, plans);
  }

  function locate(tile, y) {
    let s = tile.segs[0];
    for (const g of tile.segs) if (y >= g.ty) s = g;
    return { k: s.k, y: s.sy + clamp(y - s.ty, 0, s.h) };
  }

  /**
   * Ramène les blocs renvoyés pour une tuile dans le repère des images.
   * Un bloc vu par deux tuiles (recouvrement) appartient à celle qui contient son centre.
   */
  function placeBlocks(tile, blocks, plans, w) {
    const out = [];
    for (const b of blocks) {
      const q = b && b.boite, t = b && typeof b.fr === 'string' ? b.fr.trim() : '';
      if (!t || !Array.isArray(q) || q.length !== 4 || !q.every(Number.isFinite)) continue;
      const x1 = clamp(Math.min(q[0], q[2]), 0, w), x2 = clamp(Math.max(q[0], q[2]), 0, w);
      const y1 = clamp(Math.min(q[1], q[3]), 0, tile.h), y2 = clamp(Math.max(q[1], q[3]), 0, tile.h);
      if (x2 - x1 < 6 || y2 - y1 < 6) continue;
      const mid = locate(tile, (y1 + y2) / 2);
      if (!tile.parts.some(p => p.k === mid.k && mid.y >= p.y0 - 20 && mid.y <= p.y1 + 20)) continue;
      const a = locate(tile, y1), z = locate(tile, y2 - 1);
      const bottom = z.y + 1 + (z.k > a.k ? plans[a.k].h : 0);
      out.push({ k: a.k, box: [x1, a.y, x2, bottom], src: String(b.texte || '').trim(), fr: t });
    }
    return out;
  }

  /* ---------- Repérage des lettres au pixel près ---------- */

  const SOFT = 14;          // écart maximal entre deux pixels voisins d'un même fond

  const distTo = (b, x, y) => Math.hypot(Math.max(b[0] - x, 0, x - b[2]), Math.max(b[1] - y, 0, y - b[3]));

  /**
   * La boîte donnée par le modèle est approximative. On cherche sous elle la plus
   * grande zone lisse d'un seul tenant (l'intérieur de la bulle, même en dégradé) ;
   * ce qui est enfermé dedans, ce sont les lettres. Renvoie null si le texte est posé
   * directement sur le dessin.
   */
  function findLetters(px, w, h, box, rivals) {
    const N = w * h, bw = box[2] - box[0], bh = box[3] - box[1];
    const soft = new Uint8Array(N);
    const near = (i, j) => Math.abs(px[i] - px[j]) <= SOFT && Math.abs(px[i + 1] - px[j + 1]) <= SOFT && Math.abs(px[i + 2] - px[j + 2]) <= SOFT;
    for (let y = 1; y < h - 1; y++) for (let x = 1, p = y * w + 1; x < w - 1; x++, p++) {
      const i = p * 4;
      if (px[i + 3] && near(i, i + 4) && near(i, i - 4) && near(i, i + w * 4) && near(i, i - w * 4)) soft[p] = 1;
    }
    const mx = Math.max(22, bw * 0.12), my = Math.max(18, bh * 0.18);
    const sx1 = Math.round(clamp(box[0] - mx, 0, w)), sx2 = Math.round(clamp(box[2] + mx, 0, w));
    const sy1 = Math.round(clamp(box[1] - my, 0, h)), sy2 = Math.round(clamp(box[3] + my, 0, h));
    const inS = (x, y) => x >= sx1 && x < sx2 && y >= sy1 && y < sy2;

    // Fond : la zone lisse la plus étendue sous la boîte
    const zone = new Int32Array(N), queue = new Int32Array(N);
    let ids = 0, bg = 0, bgIn = 0;
    for (let y = sy1; y < sy2; y++) for (let x = sx1; x < sx2; x++) {
      const p0 = y * w + x;
      if (!soft[p0] || zone[p0]) continue;
      const id = ++ids;
      let head = 0, tail = 0, inside = 0;
      queue[tail++] = p0; zone[p0] = id;
      while (head < tail) {
        const p = queue[head++];
        if (inS(p % w, (p / w) | 0)) inside++;
        for (const q of [p - 1, p + 1, p - w, p + w]) if (soft[q] && !zone[q]) { zone[q] = id; queue[tail++] = q; }
      }
      if (inside > bgIn) { bgIn = inside; bg = id; }
    }
    if (bgIn < 0.22 * (sx2 - sx1) * (sy2 - sy1)) return null;
    const base = [0, 0, 0];
    for (let y = sy1; y < sy2; y++) for (let x = sx1; x < sx2; x++) {
      const p = y * w + x;
      if (zone[p] === bg) for (let ch = 0; ch < 3; ch++) base[ch] += px[p * 4 + ch] / bgIn;
    }

    // Tout ce qui n'est pas le fond, en morceaux d'un seul tenant
    const lab = new Int32Array(N), comps = [null];
    const gx1 = Math.max(0, sx1 - (bw * 0.6 | 0)), gx2 = Math.min(w, sx2 + (bw * 0.6 | 0));
    const gy1 = Math.max(0, sy1 - (bh * 0.6 | 0)), gy2 = Math.min(h, sy2 + (bh * 0.6 | 0));
    for (let y = gy1; y < gy2; y++) for (let x = gx1; x < gx2; x++) {
      const p0 = y * w + x;
      if (zone[p0] === bg || lab[p0]) continue;
      const c = { id: comps.length, x1: x, x2: x, y1: y, y2: y, area: 0, dev: 0, edge: false };
      let head = 0, tail = 0;
      queue[tail++] = p0; lab[p0] = c.id;
      while (head < tail) {
        const p = queue[head++], X = p % w, Y = (p / w) | 0;
        c.area++;
        const dev = Math.abs(px[p * 4] - base[0]) + Math.abs(px[p * 4 + 1] - base[1]) + Math.abs(px[p * 4 + 2] - base[2]);
        if (dev > c.dev) c.dev = dev;
        if (X < c.x1) c.x1 = X; if (X > c.x2) c.x2 = X;
        if (Y < c.y1) c.y1 = Y; if (Y > c.y2) c.y2 = Y;
        if (X === 0 || Y === 0 || X === w - 1 || Y === h - 1) { c.edge = true; }
        for (let dy = -1; dy <= 1; dy++) for (let dx = -1; dx <= 1; dx++) {
          const nx = X + dx, ny = Y + dy;
          if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
          const q = ny * w + nx;
          if (zone[q] !== bg && !lab[q]) { lab[q] = c.id; queue[tail++] = q; }
        }
      }
      c.cx = (c.x1 + c.x2) / 2; c.cy = (c.y1 + c.y2) / 2; c.h = c.y2 - c.y1 + 1; c.w = c.x2 - c.x1 + 1;
      comps.push(c);
    }

    const mine = c => { const d = distTo(box, c.cx, c.cy); return rivals.every(r => distTo(r, c.cx, c.cy) > d || (d === 0 && distTo(r, c.cx, c.cy) > 0)); };
    // Enfermés dans la bulle : lettres, mais aussi grains de compression et traits de décor
    const inner = comps.slice(1).filter(c => !c.edge && c.h <= Math.max(70, (sy2 - sy1) * 1.1) && c.w <= (sx2 - sx1) * 1.15);
    const mid = (list, f) => list.map(f).sort((a, b) => a - b)[list.length >> 1];
    const tall = inner.filter(c => c.h >= 8 && c.area >= 12 && inS(c.cx, c.cy) && mine(c));
    if (!tall.length) return null;
    const peak = Math.max(...tall.map(c => c.dev)), sharp = tall.filter(c => c.dev >= peak * 0.6);
    const cap = mid(sharp, c => c.h), strong = mid(sharp, c => c.dev) * 0.55;
    const inked = inner.filter(c => c.dev >= strong && c.area >= 3 && mine(c));
    let kept = inked.filter(c => inS(c.cx, c.cy)), rest = inked.filter(c => !kept.includes(c) && c.h <= cap * 2.2 && c.w <= cap * 12);

    // Une ligne oubliée par la boîte : on l'ajoute si elle touche presque le reste
    const bounds = list => list.reduce((r, c) => [Math.min(r[0], c.x1), Math.min(r[1], c.y1), Math.max(r[2], c.x2 + 1), Math.max(r[3], c.y2 + 1)], [1e9, 1e9, -1, -1]);
    let u = bounds(kept);
    for (let grew = true; grew;) {
      const add = rest.filter(c => {
        const gx = Math.max(u[0] - c.x2, c.x1 - u[2], 0), gy = Math.max(u[1] - c.y2, c.y1 - u[3], 0);
        return c.h >= cap * 0.5 ? gx <= cap * 0.7 && gy <= cap * 0.8 : gx <= cap * 0.35 && gy <= cap * 0.2;
      });
      grew = add.length > 0;
      if (grew) { kept = kept.concat(add); rest = rest.filter(c => !add.includes(c)); u = bounds(kept); }
    }

    // Est-ce bien du texte ? Assez d'encre, réparti sur la largeur annoncée.
    const cols = new Uint8Array(w);
    for (const c of kept) cols.fill(1, c.x1, c.x2 + 1);
    let filled = 0;
    for (let x = Math.max(0, Math.round(box[0])); x < Math.min(w, box[2]); x++) filled += cols[x];
    const ink = kept.reduce((n, c) => n + c.area, 0), size = (u[2] - u[0]) * (u[3] - u[1]);
    if (ink < size * 0.05 || ink > size * 0.9 || filled < bw * 0.45 || u[3] - u[1] < bh * 0.4) return null;

    const letter = new Uint8Array(comps.length), hole = new Uint8Array(comps.length);
    for (const c of kept) letter[c.id] = 1;
    // Un autre texte ou un dessin bien marqué dans la même bulle reste un obstacle
    for (const c of inner) if (letter[c.id] || c.dev < strong || c.area < 3) hole[c.id] = 1;
    const mask = new Uint8Array(N), room = new Uint8Array(N), heart = new Uint8Array(N);
    for (let p = 0; p < N; p++) {
      if (zone[p] === bg) room[p] = 1;
      else if (lab[p] && hole[lab[p]]) room[p] = 1;
      if (lab[p] && letter[lab[p]]) {
        mask[p] = 1;
        if (Math.abs(px[p * 4] - base[0]) + Math.abs(px[p * 4 + 1] - base[1]) + Math.abs(px[p * 4 + 2] - base[2]) > peak * 0.55) heart[p] = 1;
      }
    }
    // On garde ses distances avec cet autre texte
    const gap = Math.round(cap * 0.4);
    for (const c of inner) if (!hole[c.id]) for (let y = Math.max(0, c.y1 - gap); y <= Math.min(h - 1, c.y2 + gap); y++) room.fill(0, y * w + Math.max(0, c.x1 - gap), y * w + Math.min(w, c.x2 + gap + 1));
    // room = intérieur de la bulle, lettres comprises ; bgMask = fond seul
    const bgMask = new Uint8Array(N);
    for (let p = 0; p < N; p++) if (zone[p] === bg) bgMask[p] = 1;
    return { box: u, mask, room, bgMask, cap: capHeight(heart, w, u, cap) };
  }

  /**
   * Texte posé sur le dessin (noms, étiquettes) : pas de fond uni, on cherche donc des formes
   * de la taille d'une lettre, presque blanches ou presque noires, alignées sous la boîte.
   */
  function findLoose(px, w, h, box, rivals, nChars) {
    const bw = box[2] - box[0], bh = box[3] - box[1], n = Math.max(2, nChars);
    const guess = clamp(0.67 * Math.sqrt((bw * bh) / (n * 0.7)), 12, 90), m = Math.max(26, guess);
    const x1 = Math.round(clamp(box[0] - m, 0, w)), x2 = Math.round(clamp(box[2] + m, 0, w)), y1 = Math.round(clamp(box[1] - m, 0, h)), y2 = Math.round(clamp(box[3] + m, 0, h));
    const sw = x2 - x1, sh = y2 - y1, queue = new Int32Array(sw * sh);
    let best = null;
    for (const light of [true, false]) {
      const on = new Uint8Array(sw * sh), lab = new Int32Array(sw * sh), comps = [];
      for (let y = 0; y < sh; y++) for (let x = 0; x < sw; x++) {
        const i = ((y + y1) * w + x + x1) * 4, a = px[i], b = px[i + 1], c = px[i + 2];
        if (px[i + 3] && (light ? Math.min(a, b, c) >= 190 : Math.max(a, b, c) <= 72)) on[y * sw + x] = 1;
      }
      for (let p0 = 0; p0 < sw * sh; p0++) {
        if (!on[p0] || lab[p0]) continue;
        const c = { id: comps.length + 1, x1: sw, y1: sh, x2: 0, y2: 0, area: 0 };
        let head = 0, tail = 0;
        queue[tail++] = p0; lab[p0] = c.id;
        while (head < tail) {
          const p = queue[head++], X = p % sw, Y = (p / sw) | 0;
          c.area++; c.x1 = Math.min(c.x1, X); c.x2 = Math.max(c.x2, X); c.y1 = Math.min(c.y1, Y); c.y2 = Math.max(c.y2, Y);
          for (let dy = -1; dy <= 1; dy++) for (let dx = -1; dx <= 1; dx++) {
            const nx = X + dx, ny = Y + dy, q = ny * sw + nx;
            if (nx >= 0 && ny >= 0 && nx < sw && ny < sh && on[q] && !lab[q]) { lab[q] = c.id; queue[tail++] = q; }
          }
        }
        c.cx = (c.x1 + c.x2) / 2; c.cy = (c.y1 + c.y2) / 2; c.h = c.y2 - c.y1 + 1; c.w = c.x2 - c.x1 + 1;
        comps.push(c);
      }
      let ok = comps.filter(c => c.x1 > 0 && c.y1 > 0 && c.x2 < sw - 1 && c.y2 < sh - 1 && c.h >= guess * 0.45 && c.h <= guess * 1.8 && c.w <= c.h * 4 && c.area >= c.h * 1.2
        && rivals.every(r => distTo(r, c.cx + x1, c.cy + y1) > distTo(box, c.cx + x1, c.cy + y1)));
      if (ok.length < 2) continue;
      const cap = ok.map(c => c.h).sort((a, b) => a - b)[ok.length >> 1];
      ok = ok.filter(c => c.h <= cap * 1.6 && c.h >= cap * 0.55 && ok.some(o => o !== c && Math.abs(o.cy - c.cy) <= cap * 0.7 && Math.max(o.x1 - c.x2, c.x1 - o.x2) <= cap * 1.1));
      if (ok.length >= Math.max(2, n * 0.4) && (!best || ok.length > best.ok.length)) best = { ok, lab, cap, light };
    }
    if (!best) return null;
    const keep = new Uint8Array(sw * sh + 1), mask = new Uint8Array(w * h), u = [w, h, 0, 0];
    let k = 0, mx = 0, my = 0, sxx = 0, syy = 0, sxy = 0;
    for (const c of best.ok) { keep[c.id] = 1; k++; mx += c.cx; my += c.cy; u[0] = Math.min(u[0], c.x1 + x1); u[1] = Math.min(u[1], c.y1 + y1); u[2] = Math.max(u[2], c.x2 + x1 + 1); u[3] = Math.max(u[3], c.y2 + y1 + 1); }
    for (let y = 0; y < sh; y++) for (let x = 0; x < sw; x++) if (keep[best.lab[y * sw + x]]) mask[(y + y1) * w + x + x1] = 1;
    // Inclinaison : axe principal des lettres
    mx /= k; my /= k;
    for (const c of best.ok) { sxx += (c.cx - mx) ** 2; syy += (c.cy - my) ** 2; sxy += (c.cx - mx) * (c.cy - my); }
    const tilt = 0.5 * Math.atan2(2 * sxy, sxx - syy) * 180 / Math.PI, long = sxx > syy * 6 && k >= n * 0.55;
    return { box: u, mask, cap: best.cap, light: best.light, tilt: long && Math.abs(tilt) > 3 && Math.abs(tilt) < 25 ? tilt : 0 };
  }

  /** Hauteur des capitales : médiane des lignes de texte, mesurée sans la lueur ni l'ombre. */
  function capHeight(mask, w, u, fallback) {
    const runs = [];
    for (let y = u[1], s = -1; y <= u[3]; y++) {
      let n = 0;
      if (y < u[3]) for (let x = u[0]; x < u[2]; x++) n += mask[y * w + x];
      if (n > 1 && s < 0) s = y;
      else if (n <= 1 && s >= 0) { if (y - s >= fallback * 0.45) runs.push(y - s); s = -1; }
    }
    runs.sort((a, b) => a - b);
    const m = runs.length ? runs[runs.length >> 1] : fallback;
    return m > fallback * 1.5 ? fallback : m;
  }

  /* ---------- Effacement ---------- */

  /**
   * Remplit les pixels marqués 0 dans `known` à partir des pixels marqués 1 : on moyenne en
   * descendant d'échelle, on redescend en interpolant, puis on lisse. Suit les dégradés.
   */
  function inpaint(rgb, known, w, h) {
    const levels = [];
    let c = new Float32Array(w * h * 4), lw = w, lh = h;
    for (let p = 0; p < w * h; p++) if (known[p]) { c[p * 4] = rgb[p * 3]; c[p * 4 + 1] = rgb[p * 3 + 1]; c[p * 4 + 2] = rgb[p * 3 + 2]; c[p * 4 + 3] = 1; }
    levels.push({ c, w, h });
    while (lw > 1 || lh > 1) {
      const nw = (lw + 1) >> 1, nh = (lh + 1) >> 1, d = new Float32Array(nw * nh * 4);
      for (let y = 0; y < lh; y++) for (let x = 0; x < lw; x++) {
        const s = (y * lw + x) * 4, t = ((y >> 1) * nw + (x >> 1)) * 4;
        d[t] += c[s]; d[t + 1] += c[s + 1]; d[t + 2] += c[s + 2]; d[t + 3] += c[s + 3];
      }
      for (let t = 0; t < d.length; t += 4) if (d[t + 3] > 1) { const k = 1 / d[t + 3]; d[t] *= k; d[t + 1] *= k; d[t + 2] *= k; d[t + 3] = 1; }
      levels.push({ c: d, w: nw, h: nh });
      c = d; lw = nw; lh = nh;
    }
    for (let l = levels.length - 2; l >= 0; l--) {
      const f = levels[l], g = levels[l + 1];
      for (let y = 0; y < f.h; y++) for (let x = 0; x < f.w; x++) {
        const s = (y * f.w + x) * 4, miss = 1 - f.c[s + 3];
        if (miss <= 0) continue;
        const gx = clamp((x - 0.5) / 2, 0, g.w - 1), gy = clamp((y - 0.5) / 2, 0, g.h - 1);
        const x0 = gx | 0, y0 = gy | 0, x1 = Math.min(x0 + 1, g.w - 1), y1 = Math.min(y0 + 1, g.h - 1), fx = gx - x0, fy = gy - y0;
        for (let ch = 0; ch < 4; ch++) {
          const a = g.c[(y0 * g.w + x0) * 4 + ch] * (1 - fx) + g.c[(y0 * g.w + x1) * 4 + ch] * fx;
          const b = g.c[(y1 * g.w + x0) * 4 + ch] * (1 - fx) + g.c[(y1 * g.w + x1) * 4 + ch] * fx;
          f.c[s + ch] += miss * (a * (1 - fy) + b * fy);
        }
      }
    }
    const top = levels[0].c;
    for (let p = 0; p < w * h; p++) if (!known[p]) {
      const k = 1 / Math.max(top[p * 4 + 3], 1e-4);
      rgb[p * 3] = top[p * 4] * k; rgb[p * 3 + 1] = top[p * 4 + 1] * k; rgb[p * 3 + 2] = top[p * 4 + 2] * k;
    }
    for (let it = 0; it < 16; it++) for (let y = 1; y < h - 1; y++) for (let x = 1; x < w - 1; x++) {
      const p = y * w + x;
      if (known[p]) continue;
      for (let ch = 0; ch < 3; ch++) rgb[p * 3 + ch] = (rgb[(p - 1) * 3 + ch] + rgb[(p + 1) * 3 + ch] + rgb[(p - w) * 3 + ch] + rgb[(p + w) * 3 + ch]) / 4;
    }
  }

  /** Halo autour des lettres (lueur, bruit de compression) : jusqu'où la couleur s'écarte-t-elle du fond ? */
  function halo(px, w, h, found) {
    const MAXD = 26, dist = new Uint8Array(w * h), [x1, y1, x2, y2] = found.box;
    let ring = [];
    for (let y = y1; y < y2; y++) for (let x = x1; x < x2; x++) if (found.mask[y * w + x]) ring.push(y * w + x);
    const mean = [null];
    for (let d = 1; d <= MAXD; d++) {
      const next = [], sum = [0, 0, 0];
      let n = 0;
      for (const p of ring) {
        const X = p % w, Y = (p / w) | 0;
        for (let dy = -1; dy <= 1; dy++) for (let dx = -1; dx <= 1; dx++) {
          const nx = X + dx, ny = Y + dy, q = ny * w + nx;
          if (nx < 0 || ny < 0 || nx >= w || ny >= h || found.mask[q] || dist[q] || !found.room[q]) continue;
          dist[q] = d; next.push(q); n++;
          sum[0] += px[q * 4]; sum[1] += px[q * 4 + 1]; sum[2] += px[q * 4 + 2];
        }
      }
      mean.push(n > 12 ? sum.map(v => v / n) : mean[d - 1]);
      ring = next;
    }
    const base = mean[MAXD];
    let reach = 2;
    if (base) {
      const seen = luminance(base) < 0.05 ? 2.5 : 6;   // sur fond noir, la moindre lueur se voit
      for (let d = 18; d > 2; d--) {
        const m = mean[d];
        if (m && Math.max(Math.abs(m[0] - base[0]), Math.abs(m[1] - base[1]), Math.abs(m[2] - base[2])) > seen) { reach = d; break; }
      }
    }
    return { dist, reach, base: base || [255, 255, 255] };
  }

  /** Repeint le fond sous les lettres. Renvoie un morceau d'image RVBA transparent ailleurs. */
  function eraseLetters(px, w, h, found) {
    const { dist, reach, base } = halo(px, w, h, found), pad = reach + 14, [bx1, by1, bx2, by2] = found.box;
    const x0 = Math.max(0, bx1 - pad), y0 = Math.max(0, by1 - pad), x1 = Math.min(w, bx2 + pad), y1 = Math.min(h, by2 + pad);
    const pw = x1 - x0, ph = y1 - y0, rgb = new Float32Array(pw * ph * 3), known = new Uint8Array(pw * ph), out = new Uint8ClampedArray(pw * ph * 4);
    const far = [];
    for (let y = 0; y < ph; y++) for (let x = 0; x < pw; x++) {
      const q = (y + y0) * w + x + x0, p = y * pw + x;
      const gone = found.mask[q] || (dist[q] && dist[q] <= reach);
      rgb[p * 3] = px[q * 4]; rgb[p * 3 + 1] = px[q * 4 + 1]; rgb[p * 3 + 2] = px[q * 4 + 2];
      known[p] = found.bgMask[q] && !gone ? 1 : 0;
      if (gone) out[p * 4 + 3] = !found.mask[q] && dist[q] === reach ? 150 : 255;
      if (found.mask[q]) far.push([Math.abs(px[q * 4] - base[0]) + Math.abs(px[q * 4 + 1] - base[1]) + Math.abs(px[q * 4 + 2] - base[2]), px[q * 4], px[q * 4 + 1], px[q * 4 + 2]]);
    }
    inpaint(rgb, known, pw, ph);
    for (let p = 0; p < pw * ph; p++) if (out[p * 4 + 3]) { out[p * 4] = rgb[p * 3]; out[p * 4 + 1] = rgb[p * 3 + 1]; out[p * 4 + 2] = rgb[p * 3 + 2]; }
    // Couleur du texte : médiane des pixels les plus éloignés du fond
    far.sort((a, b) => b[0] - a[0]);
    const top = far.slice(0, Math.max(1, far.length * 0.35 | 0));
    const med = i => top.map(v => v[i]).sort((a, b) => a - b)[top.length >> 1];
    return { x: x0, y: y0, w: pw, h: ph, data: out, base, color: readable([med(1), med(2), med(3)], base) };
  }

  /**
   * Efface un texte posé sur le dessin en interpolant ce qui l'entoure, bords fondus.
   * `loose` : lettres repérées ; sans elles, c'est tout le rectangle qui est repris.
   */
  function smudge(px, w, h, box, loose) {
    const fade = 5, r = loose ? clamp(Math.round(loose.cap * 0.34), 5, 13) : 6, b = loose ? loose.box : box.map(Math.round), pad = r + fade + 12;
    const x0 = Math.max(0, b[0] - pad), y0 = Math.max(0, b[1] - pad), x1 = Math.min(w, b[2] + pad), y1 = Math.min(h, b[3] + pad);
    const pw = x1 - x0, ph = y1 - y0, N = pw * ph, rgb = new Float32Array(N * 3), known = new Uint8Array(N), out = new Uint8ClampedArray(N * 4);
    // Distance au texte, en pixels (approchée : 1 par pas droit, 1,4 par diagonale)
    const dist = new Float32Array(N).fill(1e3);
    for (let y = 0; y < ph; y++) for (let x = 0; x < pw; x++) {
      const X = x + x0, Y = y + y0;
      if (loose ? loose.mask[Y * w + X] : X >= b[0] && X < b[2] && Y >= b[1] && Y < b[3]) dist[y * pw + x] = 0;
    }
    const relax = (p, q, d) => { if (dist[q] + d < dist[p]) dist[p] = dist[q] + d; };
    for (let y = 1; y < ph; y++) for (let x = 1; x < pw - 1; x++) { const p = y * pw + x; relax(p, p - 1, 1); relax(p, p - pw, 1); relax(p, p - pw - 1, 1.4); relax(p, p - pw + 1, 1.4); }
    for (let y = ph - 2; y >= 0; y--) for (let x = pw - 2; x > 0; x--) { const p = y * pw + x; relax(p, p + 1, 1); relax(p, p + pw, 1); relax(p, p + pw + 1, 1.4); relax(p, p + pw - 1, 1.4); }
    for (let y = 0; y < ph; y++) for (let x = 0; x < pw; x++) {
      const p = y * pw + x, q = ((y + y0) * w + x + x0) * 4;
      for (let ch = 0; ch < 3; ch++) rgb[p * 3 + ch] = px[q + ch];
      known[p] = dist[p] > r && px[q + 3] ? 1 : 0;
      if (px[q + 3]) out[p * 4 + 3] = Math.round(255 * clamp((r + fade - dist[p]) / fade, 0, 1));
    }
    inpaint(rgb, known, pw, ph);
    const base = [0, 0, 0];
    let n = 0;
    for (let p = 0; p < N; p++) {
      for (let ch = 0; ch < 3; ch++) out[p * 4 + ch] = rgb[p * 3 + ch];
      if (dist[p] <= r) { n++; for (let ch = 0; ch < 3; ch++) base[ch] += rgb[p * 3 + ch]; }
    }
    const mean = n ? base.map(v => v / n) : [128, 128, 128], white = loose ? loose.light : luminance(mean) < 0.4;
    return { x: x0, y: y0, w: pw, h: ph, data: out, base: mean, color: white ? [255, 255, 255] : [17, 17, 17], stroke: white ? [14, 14, 20] : [255, 255, 255] };
  }

  const luminance = c => c.map(v => { v /= 255; return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4; }).reduce((s, v, i) => s + v * [0.2126, 0.7152, 0.0722][i], 0);
  function readable(color, base) {
    const a = luminance(color), b = luminance(base);
    if ((Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05) >= 3) return Math.max(...color) < 60 ? [17, 17, 17] : color;
    return b > 0.4 ? [17, 17, 17] : [255, 255, 255];
  }

  /* ---------- Mise en page du français ---------- */

  const NBSP = '\u00a0';

  /** Espaces insécables, points de suspension, et capitales si l'original est en capitales. */
  function typography(fr, src) {
    let t = fr.replace(/\s+/g, ' ').trim()
      .replace(/\.{3,}/g, '…').replace(/'/g, '’')
      .replace(/\s*([!?]+)/g, (m, p, i) => (i === 0 ? p : NBSP + p))
      .replace(/([…!?])\u00a0(?=[!?])/g, '$1')
      .replace(/ ([-–—]) /g, NBSP + '$1 ')
      .replace(/\s+([:;»])/g, NBSP + '$1').replace(/«\s*/g, '«' + NBSP).replace(/\s+([,.…])/g, '$1');
    const alpha = src.replace(/[^\p{L}]/gu, ''), caps = alpha.replace(/[^\p{Lu}]/gu, '').length;
    if (!alpha.length || caps >= alpha.length * 0.7) t = t.toLocaleUpperCase('fr-FR');
    return t;
  }

  const letters = t => t.normalize('NFD').replace(/[^\p{L}\p{N}]/gu, '').toLowerCase();
  const sameText = (a, b) => letters(a) === letters(b);

  /** Répartit les mots sur des lignes de largeurs données ; null si ça ne tient pas. */
  function breakLines(words, space, widths) {
    const W = words.length, n = widths.length, cost = [new Float64Array(W + 1).fill(Infinity)], from = [];
    if (n > W) return null;
    cost[0][0] = 0;
    for (let i = 0; i < n; i++) {
      const row = new Float64Array(W + 1).fill(Infinity), back = new Int16Array(W + 1);
      for (let a = i; a < W; a++) {
        if (cost[i][a] === Infinity) continue;
        for (let b = a, used = 0; b < W; b++) {
          used += words[b].w + (b > a && !words[b].glued ? space : 0);
          if (used > widths[i]) break;
          const c = cost[i][a] + ((widths[i] - used) / widths[i]) ** 2
            + (b === a && W > 2 && words[a].t.length < 3 ? 0.15 : 0) + (b + 1 < W && words[b + 1].glued ? 0.6 : 0);
          if (c < row[b + 1]) { row[b + 1] = c; back[b + 1] = a; }
        }
      }
      cost.push(row); from.push(back);
    }
    if (cost[n][W] === Infinity) return null;
    const lines = [], len = [];
    for (let i = n - 1, b = W; i >= 0; i--) {
      const a = from[i][b], part = words.slice(a, b);
      lines.unshift(part.reduce((s, x, j) => s + (j && !x.glued ? ' ' : '') + x.t, ''));
      len.unshift(part.reduce((s, x, j) => s + (j && !x.glued ? space : 0) + x.w, 0));
      b = a;
    }
    // Un lettreur évite la ligne courte coincée entre deux longues
    let dip = 0;
    for (let i = 1; i < n - 1; i++) dip = Math.max(dip, (Math.min(len[i - 1], len[i + 1]) - len[i]) / Math.max(...len));
    return { lines, cost: cost[n][W] / n + dip };
  }

  const CAP = 0.67, LEADING = 1.12;   // Comic Neue : hauteur des capitales ; interligne
  const SAME = 0.92 / CAP;            // corps équivalent à l'original, dont la hauteur mesurée compte aussi le flou des bords

  /**
   * Place `text` dans `room` (1 = libre), centré sur l'original, à la plus grande taille
   * qui tient. `measure` donne la largeur d'un texte pour un corps de 1 px.
   */
  function fitText(text, measure, room, w, h, box, size0, limits, minSize) {
    const words = [];
    for (const t of text.split(' ')) t.split(/(?<=\p{L}{2,}-)(?=\p{L}{2,})/u).forEach((s, i) => words.push({ t: s, w1: measure(s), glued: i > 0 }));
    const space = measure('a a') - measure('aa');
    const [lx1, ly1, lx2, ly2] = limits;
    const cy0 = (box[1] + box[3]) / 2, cx0 = (box[0] + box[2]) / 2;

    // Centre de la bulle à la hauteur du texte : autre axe possible si l'original est décalé
    let mid = 0, seen = 0;
    const span = (cx, y) => {
      if (y < 0 || y >= h || !room[y * w + cx]) return null;
      let l = cx, r = cx;
      while (l - 1 >= lx1 && room[y * w + l - 1]) l--;
      while (r + 1 < lx2 && room[y * w + r + 1]) r++;
      return [l, r + 1];
    };
    for (let y = Math.max(0, box[1] | 0); y < box[3]; y += 3) { const s = span(Math.round(cx0), y); if (s) { mid += (s[0] + s[1]) / 2; seen++; } }
    const axes = [Math.round(cx0)];
    if (seen && Math.abs(mid / seen - cx0) > 4) axes.push(Math.round(mid / seen));

    const cache = new Map();
    const half = (cx, y) => {
      const key = y * 4096 + cx;
      if (!cache.has(key)) { const s = span(cx, y); cache.set(key, s ? Math.min(cx - s[0], s[1] - cx) : 0); }
      return cache.get(key);
    };
    const attempt = (s, sx, cx, cy) => {
      const lh = LEADING * s, pad = Math.max(5, 0.2 * s), scaled = words.map(q => ({ t: q.t, w: q.w1 * s * sx, glued: q.glued }));
      let best = null;
      for (let n = 1; n <= Math.min(words.length, 16); n++) {
        const ink = (n - 1) * lh + CAP * s, top = cy - ink / 2;
        if (top < ly1 || top + ink > ly2) break;
        const widths = [];
        for (let i = 0; i < n; i++) {
          let m = Infinity;
          for (let y = Math.floor(top + i * lh - 2); y <= top + i * lh + CAP * s + 2; y += 2) m = Math.min(m, half(cx, y));
          widths.push(2 * (m - pad));
        }
        if (Math.min(...widths) <= 0) continue;
        const r = breakLines(scaled, space * s * sx, widths);
        if (r && (!best || r.cost < best.cost)) best = { cost: r.cost, size: s, sx, lines: r.lines.map((t, i) => ({ t, x: cx, y: top + i * lh + CAP * s })) };
      }
      return best;
    };
    // sx < 1 : lettres resserrées, comme le font les lettreurs dans les bulles étroites
    const search = sx => {
      let top = null, first = 0;
      for (let s = size0; s >= minSize && s >= first * 0.8; s *= 0.96) for (const dy of [0, -0.4, 0.4, -0.8, 0.8]) for (const cx of axes) {
        const hit = attempt(s, sx, cx, cy0 + dy * s);
        if (!hit) continue;
        first = first || s;
        hit.score = s * (1 - 0.35 * Math.min(1, hit.cost) - 0.2 * Math.abs(dy)) * (sx < 1 ? 0.9 : 1);
        if (!top || hit.score > top.score) top = hit;
      }
      return top;
    };
    const plain = search(1);
    if (plain && plain.size >= size0 * 0.75) return plain;
    const tight = search(0.8);
    return !plain || (tight && tight.score > plain.score) ? tight : plain;
  }

  /** Aire libre pour le texte d'un bloc : l'intérieur de sa bulle, moins ce qui est plus proche d'un voisin. */
  function ownRoom(room, w, h, box, rivals) {
    if (!rivals.length) return room;
    const out = room.slice();
    for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
      const p = y * w + x;
      if (!out[p]) continue;
      const d = distTo(box, x, y);
      for (const r of rivals) if (distTo(r, x, y) < d + 4) { out[p] = 0; break; }
    }
    return out;
  }

  /**
   * Bloc complet : efface l'original et met en page le français.
   * `px` est une fenêtre RVBA autour du bloc, `box` et `rivals` sont dans son repère.
   */
  function renderBlock(px, w, h, block, box, rivals, found, measure) {
    if (sameText(block.fr, block.src)) return null;   // cri ou nom identique : l'original est plus beau
    const text = typography(block.fr, block.src), bw = box[2] - box[0], bh = box[3] - box[1];
    const chars = Math.max(1, block.src.replace(/\s/g, '').length || text.length);
    if (found) {
      const patch = eraseLetters(px, w, h, found), b = found.box, fw = b[2] - b[0], fh = b[3] - b[1];
      const size0 = clamp(found.cap * SAME, 16, 120), cx = (b[0] + b[2]) / 2, cy = (b[1] + b[3]) / 2;
      const lim = (kx, ky) => [Math.max(0, cx - fw * kx - 34), Math.max(0, cy - fh * ky - 34), Math.min(w, cx + fw * kx + 34), Math.min(h, cy + fh * ky + 34)];
      const room = ownRoom(found.room, w, h, b, rivals), floor = Math.max(17, Math.min(size0 * 0.62, 24));
      let fit = fitText(text, measure, room, w, h, b, size0, lim(0.68, 0.75), floor)
        || fitText(text, measure, room, w, h, b, size0, lim(1.3, 1.6), Math.max(15, floor * 0.8));
      let stroke = null;
      if (!fit) {   // bulle trop étroite : on déborde, avec un liseré de la couleur du fond
        const all = new Uint8Array(w * h).fill(1);
        fit = fitText(text, measure, ownRoom(all, w, h, b, rivals), w, h, b, size0, lim(0.85, 1), 15) || fitText(text, measure, all, w, h, b, size0, [0, 0, w, h], 12);
        stroke = patch.base;
      }
      return fit && { patch, fit, color: patch.color, stroke };
    }
    const n = block.src.replace(/[^\p{L}\p{N}]/gu, '').length, loose = findLoose(px, w, h, box, rivals, n), b = loose ? loose.box : box;
    const patch = smudge(px, w, h, box, loose), all = new Uint8Array(w * h).fill(1), tw = b[2] - b[0], th = b[3] - b[1];
    const size0 = clamp(loose ? loose.cap * SAME : 0.88 * Math.sqrt((bw * bh) / (chars * 0.62 * LEADING)), 20, 80), cx = (b[0] + b[2]) / 2, cy = (b[1] + b[3]) / 2;
    const lim = k => [Math.max(0, cx - tw * k - 14), Math.max(0, cy - th * k - 14), Math.min(w, cx + tw * k + 14), Math.min(h, cy + th * k + 14)];
    const room = ownRoom(all, w, h, b, rivals);
    const fit = fitText(text, measure, room, w, h, b, size0, lim(0.55), Math.max(19, size0 * 0.75))
      || fitText(text, measure, all, w, h, b, size0, lim(0.9), 16) || fitText(text, measure, all, w, h, b, size0, [0, 0, w, h], 12);
    return fit && { patch, fit, color: patch.color, stroke: patch.stroke, tilt: loose ? loose.tilt : 0, cx, cy };
  }

  const core = { rowActivity, planImage, innerTiles, jointTile, placeBlocks, findLetters, findLoose, inpaint, typography, breakLines, fitText, renderBlock, OVERLAP, TILE_MAX };
  if (typeof module === 'object' && module && module.exports) { module.exports = core; return; }

  /* ======================================================================
   * 2. TRADUCTION — appel à l'API Claude
   * ==================================================================== */

  // Prix en dollars par million de jetons ; `read` : part payée pour les consignes déjà en cache ;
  // `guess` : estimation affichée pour un chapitre d'une quarantaine d'images.
  const MODELS = {
    haiku: { id: 'claude-haiku-5-5', label: 'Rapide', name: 'Haiku', guess: '0,03', in: 0.1, out: 0.5, read: 0.1 },
    sonnet: { id: 'claude-sonnet-5-6', label: 'Soignée', name: 'Sonnet', guess: '0,60', in: 2, out: 10, read: 0.05 },
    opus: { id: 'claude-opus-5-6', label: 'Maximale', name: 'Opus', guess: '1,30', in: 4, out: 20, read: 0.05 },
  };
  const API = 'https://api.anthropic.com/v1/messages';

  const RULES = `Tu traduis des webtoons en français pour une personne qui lit le chapitre en le faisant défiler. On te donne un morceau de la bande. Relève chaque texte à traduire et donne sa traduction.

À relever : bulles, pensées, narration, fenêtres de système ou de statut, noms et étiquettes écrits sur le dessin.
À ignorer : bruitages dessinés, textes en japonais, coréen ou chinois, filigranes, adresses de sites, crédits de l'équipe de traduction, publicités.

Découpage : une entrée par bulle ou par cadre. Toutes les lignes d'une même bulle vont dans une seule entrée. Deux bulles distinctes, même collées l'une à l'autre, font deux entrées. Suis l'ordre de lecture : de haut en bas, puis de gauche à droite.

Pour chaque entrée :
- texte : le texte d'origine complet, avec ses majuscules, sur une seule ligne.
- fr : sa traduction, en casse normale et avec tous les accents (la mise en capitales est faite ensuite).
- boite : [x1, y1, x2, y2], le rectangle qui serre les lettres au plus près, et non la bulle entière. En pixels de cette image, origine en haut à gauche.

Traduction :
- Un français naturel et parlé, celui d'une bande dessinée publiée en France. Jamais de mot à mot.
- Garde le ton et le registre, y compris les insultes et la violence des propos.
- Reste aussi court que l'original : la place dans la bulle est limitée.
- Garde les noms propres, les crochets et la ponctuation expressive (…, !, ?).
- Choisis tu ou vous d'après le rapport entre les personnages, et tiens-t'y d'une réplique à l'autre.
- Un cri sans équivalent courant se recopie tel quel.

S'il n'y a rien à traduire, renvoie une liste vide.`;

  const SCHEMA = {
    type: 'object', additionalProperties: false, required: ['blocs'],
    properties: {
      blocs: {
        type: 'array',
        items: {
          type: 'object', additionalProperties: false, required: ['texte', 'fr', 'boite'],
          properties: { texte: { type: 'string' }, fr: { type: 'string' }, boite: { type: 'array', items: { type: 'integer' } } },
        },
      },
    },
  };

  /**
   * `stop` : inutile d'insister (clé, crédit). `calm` : tout le monde attend `wait` ms, pas seulement ce passage.
   * `final` : ce passage ne sera pas retenté. `cost` : ce que la réponse a quand même coûté.
   */
  class Trouble extends Error {
    constructor(message, more) { super(message); Object.assign(this, { stop: false, calm: false, final: false, wait: 0, cost: 0, detail: '' }, more); }
  }

  /** Requête passée par l'extension : le site ne voit ni la clé ni les réponses. */
  async function http(details) {
    let timer;
    const late = new Promise(r => { timer = setTimeout(r, details.timeout + 5000, { status: 0 }); });
    try {
      // Userscripts convertit les champs absents en « undefined » : on les donne tous
      return await Promise.race([GM.xmlHttpRequest({ user: '', password: '', overrideMimeType: '', ...details }), late]) || { status: 0 };
    } catch { return { status: 0 }; } finally { clearTimeout(timer); }
  }

  function apiTrouble(r) {
    let err = {};
    try { err = JSON.parse(r.responseText).error || {}; } catch { /* corps illisible */ }
    const detail = `${r.status}${err.message ? ' : ' + err.message : ''}`, say = `${err.type || ''} ${err.message || ''} ${JSON.stringify(err.details || '')}`;
    if (r.status === 0) return new Trouble(navigator.onLine === false ? 'Pas de connexion internet.' : 'Impossible de joindre Claude. Vérifie ta connexion.', { calm: true, wait: 5000, detail: 'réseau' });
    if (r.status === 401) return new Trouble('Claude refuse cette clé. Vérifie que tu l’as copiée en entier.', { stop: true, detail });
    if (r.status === 402 || /credit balance|billing/i.test(say)) return new Trouble('Ton compte Claude n’a plus de crédit.', { stop: true, detail });
    if (/spend.?limit|API usage limits/i.test(say)) return new Trouble('La limite de dépense de ton compte Claude est atteinte.', { stop: true, detail });
    if (r.status === 403 || r.status === 404) return new Trouble('Cette clé n’a pas accès à cette qualité de traduction. Essaies-en une autre.', { stop: true, detail });
    if (r.status === 429) {
      const after = /retry-after:\s*(\d+)/i.exec(r.responseHeaders || '');
      return new Trouble('Trop de demandes d’un coup : je ralentis.', { calm: true, wait: clamp(after ? after[1] * 1000 : 15000, 2000, 90000), detail });
    }
    if (r.status >= 500) return new Trouble('Claude est surchargé en ce moment.', { calm: true, wait: 5000, detail });
    return new Trouble('Claude n’a pas accepté la demande.', { stop: true, detail });
  }

  async function ask(model, key, jpeg, height, title, before) {
    const said = before.map(b => `${b.src} → ${b.fr}`).join('\n');
    const body = {
      model: model.id,
      max_tokens: 8000,
      system: [{ type: 'text', text: RULES, cache_control: { type: 'ephemeral' } }],
      messages: [{
        role: 'user',
        content: [
          { type: 'image', source: { type: 'base64', media_type: 'image/jpeg', data: jpeg } },
          { type: 'text', text: `Image de ${WIDTH} × ${height} pixels.\n${title ? `Chapitre : ${title}\n` : ''}${said ? `Répliques juste avant, pour le contexte (ne pas les renvoyer) :\n${said}` : ''}`.trim() },
        ],
      }],
      output_config: { effort: 'low', format: { type: 'json_schema', schema: SCHEMA } },
    };
    const headers = {
      'content-type': 'application/json', 'x-api-key': key, 'anthropic-version': '2026-10-21',
      'anthropic-dangerous-direct-browser-access': 'true',
    };
    if (model === MODELS.haiku) body.thinking = { type: 'disabled' };
    else { body.fallbacks = 'default'; headers['anthropic-beta'] = 'server-side-fallback-2026-07-01'; }

    const r = await http({ method: 'POST', url: API, headers, data: JSON.stringify(body), responseType: 'text', timeout: 90000 });
    if (r.status !== 200) throw apiTrouble(r);
    let msg;
    try { msg = JSON.parse(r.responseText); } catch { throw new Trouble('Réponse illisible.', { wait: 2000 }); }
    const u = msg.usage || {}, n = v => v || 0;
    const cost = (model.in * (n(u.input_tokens) + 1.25 * n(u.cache_creation_input_tokens) + model.read * n(u.cache_read_input_tokens)) + model.out * n(u.output_tokens)) / 1e6;
    if (msg.stop_reason === 'refusal') throw new Trouble('Claude a refusé de traduire un passage.', { final: true, cost });
    if (msg.stop_reason !== 'end_turn') throw new Trouble('Réponse incomplète.', { wait: 1000, cost, detail: msg.stop_reason });
    try {
      const text = msg.content.filter(c => c.type === 'text').pop().text;
      return { blocks: JSON.parse(text).blocs.filter(b => b && b.fr && Array.isArray(b.boite)), cost };
    } catch { throw new Trouble('Réponse illisible.', { wait: 1000, cost }); }
  }

  /* ======================================================================
   * 3. LECTURE — suit le défilement, prépare la suite, affiche
   * ==================================================================== */

  const WIDTH = 800;                 // largeur de travail
  const AHEAD = 7, BEHIND = 0.7;     // écrans traduits en avance, et gardés en arrière
  const PARALLEL = 4;                // traductions simultanées
  const KEEP = 40;                   // chapitres gardés en mémoire
  const CACHE = 1;                   // à augmenter si la découpe ou les consignes changent
  const SVG = 'http://www.w3.org/2000/svg';
  const FACE = '"Traducteur webtoon", "Chalkboard SE", "Comic Sans MS", sans-serif';

  const pause = ms => new Promise(r => setTimeout(r, ms));
  const settings = { key: '', model: '', on: true };
  let chapter = null, halt = null, running = 0, loading = 0, calm = 0, imagesOk = false;

  let pen;
  const measure = t => pen.measureText(t).width / 100;
  async function loadFont() {
    try {
      const face = new FontFace('Traducteur webtoon', Uint8Array.from(atob(FONT), c => c.charCodeAt(0)).buffer, { weight: '700' });
      await face.load();
      document.fonts.add(face);
    } catch (e) { console.warn('[Traducteur webtoon] police de secours', e); }
    pen = document.createElement('canvas').getContext('2d');
    pen.font = `700 100px ${FACE}`;
  }

  /* ---------- Images du chapitre ---------- */

  function findImages() {
    if (!/\/chapter/i.test(location.pathname)) return [];
    let list = [...document.querySelectorAll('.comic-images-wrapper img')];
    // Si le site renomme ses classes : grandes images verticales de la colonne de lecture
    if (!list.length) list = [...document.querySelectorAll('main img, article img')].filter(i => sizeOf(i)[1] >= 700 && i.clientWidth >= innerWidth * 0.5);
    return list.filter(i => /^https?:/.test(urlOf(i)) && sizeOf(i)[0] >= 300);
  }
  const urlOf = i => i.src || i.currentSrc;
  const sizeOf = i => [i.naturalWidth || +i.getAttribute('width') || 0, i.naturalHeight || +i.getAttribute('height') || 0];

  /** Compare la page à ce qu'on connaît : nouveau chapitre, images ajoutées ou recréées par le site. */
  function scan() {
    const found = findImages(), urls = found.map(urlOf), path = location.pathname;
    if (!found.length) return leave();
    if (!chapter || chapter.path !== path || !chapter.pages.every((p, k) => p.url === urls[k])) { leave(); chapter = new Chapter(path, found[0].alt); }
    found.forEach((img, k) => {
      const p = chapter.pages[k];
      if (!p) { const [w, h] = sizeOf(img); chapter.pages.push({ k, img, url: urls[k], h: Math.round(h * WIDTH / w), plan: null, px: null, busy: null, failed: false, svg: null, tries: 0, after: 0 }); }
      else if (p.img !== img || (p.svg && !p.svg.isConnected)) { p.img = img; if (p.svg) attach(p); }
    });
  }
  function leave() { if (chapter) chapter.close(); chapter = null; }

  const shelf = new Map();   // traductions des chapitres ouverts, partagées si le site recrée la page

  class Chapter {
    constructor(path, alt) {
      Object.assign(this, { path, model: MODELS[settings.model], slot: `chapitre:${settings.model}:${path}`, pages: [], tiles: new Map(), painted: [], count: 0, saved: null, timer: 0, closed: false });
      this.title = (alt || document.title).replace(/\s*[-–|]?\s*page\s*\d+.*$/i, '').trim().slice(0, 120);
      this.restore().then(() => { soon(); return sweep(); }).catch(() => {});
    }
    async restore() {
      const old = shelf.get(this.slot) || await GM.getValue(this.slot).catch(() => null);
      if (!shelf.has(this.slot)) shelf.set(this.slot, old && old.v === CACHE ? old : { v: CACHE, t: 0, cost: 0, tiles: {} });
      this.saved = shelf.get(this.slot);
    }
    /** Clé d'une tuile : ses images et ses lignes, pas son numéro. Un texte ne peut pas atterrir sur une autre planche. */
    stamp(tile) {
      return tile.parts.map(({ k, y0, y1 }) => {
        let h = 0x811c9dc5;
        for (const c of this.pages[k].url.split('?')[0]) h = Math.imul(h ^ c.charCodeAt(0), 0x01000193);
        return `${(h >>> 0).toString(36)}:${y0}-${y1}`;
      }).join('+');
    }
    /** Garde une réponse payée, même si on a quitté le chapitre entre-temps. */
    remember(key, blocks, cost) {
      if (shelf.get(this.slot) !== this.saved) return;   // vidé par « Retraduire ce chapitre »
      this.saved.cost += cost; this.saved.t = Date.now();
      if (blocks) this.saved.tiles[key] = blocks;
      if (!this.timer) this.timer = setTimeout(() => this.write(), 1000);
    }
    write() {
      if (!this.timer) return;
      clearTimeout(this.timer); this.timer = 0;
      GM.setValue(this.slot, this.saved).catch(() => {});
    }
    forget() {
      clearTimeout(this.timer); this.timer = 0;
      shelf.delete(this.slot);
      return GM.deleteValue(this.slot).catch(() => {});
    }
    /** Dernières répliques déjà traduites au-dessus de la tuile. */
    before(tile) {
      const at = tile.parts[0], key = b => b.k * 1e5 + b.box[1];
      return this.painted.filter(b => key(b) < at.k * 1e5 + at.y0).sort((a, b) => key(a) - key(b)).slice(-10);
    }
    close() {
      this.closed = true;
      for (const p of this.pages) { if (p.svg) p.svg.remove(); p.svg = p.px = p.blob = null; }
    }
  }

  /** Ne garde que les derniers chapitres lus. */
  async function sweep() {
    const keys = (await GM.listValues()).filter(k => k.startsWith('chapitre:'));
    if (keys.length <= KEEP) return;
    const all = await Promise.all(keys.map(async k => [k, ((await GM.getValue(k)) || {}).t || 0]));
    for (const [k] of all.sort((a, b) => a[1] - b[1]).slice(0, keys.length - KEEP)) await GM.deleteValue(k);
  }

  /** Pixels d'une image, téléchargée par l'extension (le site interdit de les lire depuis la page). */
  function pixels(p) {
    if (p.px) return Promise.resolve(p.px);
    if (!p.busy) p.busy = decode(p).finally(() => { p.busy = null; });
    return p.busy;
  }
  async function decode(p) {
    if (!p.blob) {
      const r = await http({ method: 'GET', url: p.url, responseType: 'blob', timeout: 45000 });
      if (r.status === 0 && navigator.onLine !== false) {
        // Première image illisible : c'est presque toujours l'autorisation de l'extension. Ensuite, c'est le réseau.
        throw imagesOk ? new Trouble('Les images du chapitre ne se chargent plus. Vérifie ta connexion.', { wait: 4000, detail: 'réseau' }) : new Trouble('Je n’arrive pas à lire les images du chapitre.', { wait: 800, detail: 'accès' });
      }
      if (r.status !== 200 || !(r.response && r.response.size)) throw new Trouble('Une image du chapitre ne se charge pas.', { wait: 5000, detail: `image ${r.status}` });
      p.blob = r.response; imagesOk = true;
    }
    let pic, url;
    try { pic = await createImageBitmap(p.blob); } catch {
      url = URL.createObjectURL(p.blob);
      pic = new Image(); pic.src = url; await pic.decode();
    }
    const h = Math.round((pic.naturalHeight || pic.height) * WIDTH / (pic.naturalWidth || pic.width));
    const c = document.createElement('canvas');
    c.width = WIDTH; c.height = h;
    const ctx = c.getContext('2d', { willReadFrequently: true });
    ctx.drawImage(pic, 0, 0, WIDTH, h);
    p.px = ctx.getImageData(0, 0, WIDTH, h); p.h = h;
    c.width = c.height = 0;   // libère tout de suite la mémoire graphique, limitée sur iPhone
    if (pic.close) pic.close();
    if (url) URL.revokeObjectURL(url);
    return p.px;
  }

  async function prepare(ch, p) {
    loading++;
    try {
      const px = await pixels(p);
      await pause(0);
      p.plan = planImage(rowActivity(px.data, WIDTH, p.h), p.h);
      addTiles(ch, p.k);
    } catch (e) {
      if (ch.closed) return;
      if (!(e instanceof Trouble)) console.error('[Traducteur webtoon]', e);
      p.tries++; p.after = Date.now() + (e.wait || 4000) * p.tries;
      if (e.detail === 'accès' ? p.tries >= 2 : e.detail === 'réseau' && p.tries >= 4) stop(e);
      else if (p.tries >= 4) { p.failed = true; addTiles(ch, p.k); }   // une image cassée ne bloque pas les autres
    } finally { loading--; soon(); }
  }

  /** Ajoute les tuiles que l'image k rend possibles, y compris à cheval sur ses voisines déjà connues. */
  function addTiles(ch, k) {
    const plans = ch.pages.map(p => p.plan), known = i => !ch.pages[i] || ch.pages[i].failed || !!plans[i];
    const add = t => { if (t && !ch.tiles.has(t.id)) ch.tiles.set(t.id, { tile: t, state: 'wait', tries: 0, after: 0 }); };
    if (plans[k]) innerTiles(plans, k).forEach(add);
    if (known(k - 1)) add(jointTile(plans, k - 1));
    if (known(k + 1)) add(jointTile(plans, k));
  }

  /* ---------- File d'attente ---------- */

  /** Distance à l'écran, en pixels ; infinie hors de la zone à préparer. Ce qui est au-dessus passe après. */
  function distance(top, bottom) {
    const vh = innerHeight;
    if (bottom < 0) return -bottom > BEHIND * vh ? Infinity : -bottom * 4;
    if (top > vh) return top - vh > AHEAD * vh ? Infinity : top - vh;
    return 0;
  }
  const tileSpan = (ch, t) => {
    const a = t.parts[0], z = t.parts[t.parts.length - 1], at = (k, y) => { const p = ch.pages[k]; return p.top + y * p.scale; };
    return distance(at(a.k, a.y0), at(z.k, z.y1));
  };

  let queued = 0;
  const soon = () => { if (!queued) queued = setTimeout(() => { queued = 0; pump(); }, 120); };

  function pump() {
    const ch = chapter;
    if (!ch || !ch.saved || !ready() || halt || document.hidden) return ui.refresh();
    for (const p of ch.pages) { const r = p.img.getBoundingClientRect(); p.top = r.top; p.scale = r.width / WIDTH; p.far = distance(r.top, r.bottom); }
    const now = Date.now();
    for (const p of ch.pages) if (p.far === Infinity && p.px && !p.busy) p.px = null;
    for (const p of ch.pages.filter(q => q.far < Infinity && !q.plan && !q.failed && !q.preparing && q.after <= now).sort((a, b) => a.far - b.far)) {
      if (loading >= 2) break;
      p.preparing = true;
      prepare(ch, p).finally(() => { p.preparing = false; });
    }
    const todo = [...ch.tiles.values()].filter(t => t.state === 'wait' && t.after <= now).map(t => [t, tileSpan(ch, t.tile)]).filter(x => x[1] < Infinity).sort((a, b) => a[1] - b[1]);
    for (const [t] of todo) { if (running >= PARALLEL || now < calm) break; work(ch, t); }
    ch.waiting = [...ch.tiles.values()].some(t => t.state === 'run' && tileSpan(ch, t.tile) === 0) || ch.pages.some(p => p.far === 0 && !p.plan && !p.failed);
    ui.refresh();
  }

  async function work(ch, t) {
    t.state = 'run'; running++;
    try {
      const key = ch.stamp(t.tile);
      let blocks = ch.saved.tiles[key];
      if (!blocks) {
        const jpeg = await compose(ch, t.tile), r = await ask(ch.model, settings.key, jpeg, t.tile.h, ch.title, ch.before(t.tile));
        blocks = r.blocks;
        ch.remember(key, blocks, r.cost);
      }
      if (ch.closed) return;
      await paint(ch, t.tile, blocks);
      t.state = 'done';
    } catch (e) {
      if (e.cost) ch.remember(null, null, e.cost);
      if (ch.closed) return;
      if (!(e instanceof Trouble)) console.error('[Traducteur webtoon]', e);
      const wait = (e.wait || 2000) * ++t.tries;
      t.state = 'wait'; t.after = Date.now() + wait;
      if (e.calm) calm = Math.max(calm, t.after);
      if (e.stop) stop(e);
      else if (e.final || t.tries >= 5) { t.state = 'fail'; if (e.calm) stop(e); }
    } finally { running--; soon(); }
  }

  function stop(e) { halt = { message: e.message, detail: e.detail || '' }; ui.refresh(); }
  function retry() {
    halt = null; calm = 0;
    if (chapter) {
      for (const t of chapter.tiles.values()) if (t.state === 'fail' || t.state === 'wait') Object.assign(t, { state: 'wait', tries: 0, after: 0 });
      for (const p of chapter.pages) Object.assign(p, { tries: 0, after: 0, failed: false });
    }
    soon();
  }

  async function compose(ch, tile) {
    const c = document.createElement('canvas');
    c.width = WIDTH; c.height = tile.h;
    const ctx = c.getContext('2d');
    for (const s of tile.segs) ctx.putImageData(await pixels(ch.pages[s.k]), 0, s.ty - s.sy, 0, s.sy, WIDTH, s.h);
    const data = c.toDataURL('image/jpeg', 0.75).split(',')[1];
    c.width = c.height = 0;
    return data;
  }

  /* ---------- Affichage ---------- */

  const el = (name, attrs) => { const n = document.createElementNS(SVG, name); for (const k in attrs) n.setAttribute(k, attrs[k]); return n; };
  const sizes = new ResizeObserver(list => { for (const { target } of list) { const p = chapter && chapter.pages.find(q => q.img === target); if (p && p.svg) align(p); } });

  /** Calque posé sur l'image : mêmes coordonnées qu'elle, donc net et calé à toutes les tailles. */
  function attach(p) {
    const box = p.img.parentElement;
    if (getComputedStyle(box).position === 'static') box.style.position = 'relative';
    if (!p.svg) {
      p.svg = el('svg', { viewBox: `0 0 ${WIDTH} ${p.h}`, preserveAspectRatio: 'none', 'aria-hidden': 'true' });
      p.svg.style.cssText = 'position:absolute;z-index:1;pointer-events:none;overflow:hidden;display:block;max-width:none;margin:0';
      p.svg.append(el('g'), el('g'));
    }
    p.svg.style.visibility = settings.on ? '' : 'hidden';
    box.append(p.svg);
    align(p);
    sizes.observe(p.img);
  }
  function align(p) {
    const i = p.img, s = p.svg.style;
    s.left = i.offsetLeft + 'px'; s.top = i.offsetTop + 'px'; s.width = i.offsetWidth + 'px'; s.height = i.offsetHeight + 'px';
  }

  /** Copie une fenêtre de pixels autour d'un bloc, y compris sur les images voisines. */
  function grab(ch, shots, k, x0, y0, w, h) {
    const out = new Uint8ClampedArray(w * h * 4);
    const up = ch.pages[k - 1], down = ch.pages[k + 1];
    for (const [p, off] of [[up, up ? -up.h : 0], [ch.pages[k], 0], [down, ch.pages[k].h]]) {
      const px = p && shots.get(p.k);
      if (!px) continue;
      for (let y = Math.max(y0, off); y < Math.min(y0 + h, off + p.h); y++) {
        const from = ((y - off) * WIDTH + x0) * 4;
        out.set(px.data.subarray(from, from + w * 4), (y - y0) * w * 4);
      }
    }
    return out;
  }

  async function paint(ch, tile, raw) {
    const plans = ch.pages.map(p => p.plan), blocks = placeBlocks(tile, raw, plans, WIDTH);
    if (!blocks.length) return;
    const shots = new Map(ch.pages.filter(p => p.px).map(p => [p.k, p.px]));
    for (const { k } of tile.parts) shots.set(k, await pixels(ch.pages[k]));
    const at = b => { const [x1, y1, x2, y2] = b.box, mx = (x2 - x1) * 0.9 + 90, my = (y2 - y1) * 0.9 + 90, ox = Math.max(0, Math.floor(x1 - mx)), oy = Math.floor(y1 - my); return { ox, oy, w: Math.min(WIDTH, Math.ceil(x2 + mx)) - ox, h: Math.ceil(y2 + my) - oy }; };
    const local = (b, w) => [b.box[0] - w.ox, b.box[1] - w.oy, b.box[2] - w.ox, b.box[3] - w.oy];
    const inSame = (o, b) => ({ ...o, box: o.k === b.k ? o.box : o.box.map((v, i) => (i % 2 ? v + (o.k > b.k ? 1 : -1) * ch.pages[Math.min(o.k, b.k)].h : v)) });

    // D'abord situer toutes les lettres, puis mettre en page en évitant les voisins
    const others = ch.painted.slice();
    // Même texte vu deux fois. Deux textes voisins peuvent se chevaucher un peu : les boîtes sont approximatives.
    const twin = (o, b) => { const v = Math.abs(o.k - b.k) <= 1 ? overlap(inSame(o, b).box, b.box) : 0; return v > 0.7 || (v > 0.25 && sameText(o.src, b.src)); };
    const fresh = [];
    for (const b of blocks) if (!others.some(o => twin(o, b)) && !fresh.some(o => twin(o, b))) fresh.push(b);
    for (const b of fresh) {
      const w = at(b), rivals = fresh.filter(o => o !== b && Math.abs(o.k - b.k) <= 1).map(o => local(inSame(o, b), w));
      b.view = w; b.px = grab(ch, shots, b.k, w.ox, w.oy, w.w, w.h);
      b.found = findLetters(b.px, w.w, w.h, local(b, w), rivals);
      if (b.found) b.tight = [b.found.box[0] + w.ox, b.found.box[1] + w.oy, b.found.box[2] + w.ox, b.found.box[3] + w.oy];
      await pause(0);
    }
    for (const b of fresh) {
      if (ch.closed) return;
      const w = b.view, near = o => o !== b && Math.abs(o.k - b.k) <= 1;
      const rivals = fresh.filter(near).map(o => ({ k: o.k, box: o.out || o.tight || o.box })).concat(others.filter(near).map(o => ({ k: o.k, box: o.out }))).map(o => local(inSame(o, b), w));
      const r = renderBlock(b.px, w.w, w.h, b, local(b, w), rivals, b.found, measure);
      b.out = b.tight || b.box;
      if (r) {
        const y = r.fit.lines.map(l => l.y + w.oy), x = r.fit.lines.map(l => l.x + w.ox), half = r.fit.lines.map(l => measure(l.t) * r.fit.size * r.fit.sx / 2);
        b.out = [Math.min(...x.map((v, i) => v - half[i])), Math.min(...y) - r.fit.size * CAP, Math.max(...x.map((v, i) => v + half[i])), Math.max(...y)];
      }
      ch.painted.push({ k: b.k, box: b.tight || b.box, out: b.out, src: b.src, fr: b.fr });
      ch.count++;
      b.px = b.found = null;
      if (r) show(ch, b.k, w, r);
      await pause(0);
    }
  }

  const overlap = (a, b) => {
    const i = Math.max(0, Math.min(a[2], b[2]) - Math.max(a[0], b[0])) * Math.max(0, Math.min(a[3], b[3]) - Math.max(a[1], b[1]));
    return i / Math.min((a[2] - a[0]) * (a[3] - a[1]), (b[2] - b[0]) * (b[3] - b[1]));
  };

  const rgb = c => `rgb(${c.map(Math.round).join(',')})`;
  function show(ch, k, view, r) {
    const c = document.createElement('canvas');
    c.width = r.patch.w; c.height = r.patch.h;
    c.getContext('2d').putImageData(new ImageData(r.patch.data, r.patch.w, r.patch.h), 0, 0);
    const href = c.toDataURL();
    c.width = c.height = 0;
    const size = r.fit.size, lines = r.fit.lines, top = view.oy + Math.min(r.patch.y, lines[0].y - size), bottom = view.oy + Math.max(r.patch.y + r.patch.h, lines[lines.length - 1].y + size * 0.4);
    // Un bloc à cheval sur deux images est dessiné sur les deux, chacune n'en montrant que sa part
    for (const [q, dy] of [[k - 1, k ? ch.pages[k - 1].h : 0], [k, 0], [k + 1, -ch.pages[k].h]]) {
      const p = ch.pages[q];
      if (!p || bottom + dy <= 0 || top + dy >= p.h) continue;
      if (!p.svg) attach(p);
      const patch = el('image', { href, x: view.ox + r.patch.x, y: view.oy + dy + r.patch.y, width: r.patch.w, height: r.patch.h, preserveAspectRatio: 'none' });
      const g = el('g', { 'font-size': size.toFixed(2), 'text-anchor': 'middle', fill: rgb(r.color), stroke: rgb(r.stroke || r.color), 'stroke-width': (size * (r.stroke ? 0.24 : 0.03)).toFixed(2), 'stroke-linejoin': 'round', 'paint-order': 'stroke', transform: `translate(${view.ox} ${view.oy + dy})${r.tilt ? ` rotate(${r.tilt.toFixed(1)} ${r.cx.toFixed(1)} ${r.cy.toFixed(1)})` : ''}` });
      g.style.cssText = `font-family:${FACE};font-weight:700;font-style:normal;letter-spacing:normal;text-transform:none`;
      for (const l of lines) { const t = el('text', { transform: `translate(${l.x.toFixed(1)} ${l.y.toFixed(1)})${r.fit.sx < 1 ? ` scale(${r.fit.sx} 1)` : ''}` }); t.textContent = l.t; g.append(t); }
      p.svg.children[0].append(patch); p.svg.children[1].append(g);
      for (const n of [patch, g]) if (n.animate) n.animate([{ opacity: 0 }, { opacity: 1 }], 220);
    }
  }

  /* ======================================================================
   * 4. RÉGLAGES — un bouton rond et un panneau, isolés du style du site
   * ==================================================================== */

  const ready = () => settings.on && settings.key && MODELS[settings.model];
  const dollars = v => (v < 0.01 ? 'moins de 0,01 $' : v.toFixed(2).replace('.', ',') + ' $');

  const ui = {
    open: false,
    build() {
      this.host = document.createElement('div');
      this.host.style.cssText = 'all:initial;position:fixed;z-index:2147483000;left:0;top:0;width:0;height:0';
      const root = this.host.attachShadow({ mode: 'closed' });
      root.innerHTML = PANEL;
      this.$ = s => root.querySelector(s);
      this.$('#fab').onclick = () => this.toggle(true);
      this.$('#veil').onclick = this.$('#close').onclick = () => this.toggle(false);
      this.$('#on').onchange = e => this.save({ on: e.target.checked });
      this.$('#key').onclick = () => this.askKey();
      this.$('#drop').onclick = () => { if (confirm('Supprimer la clé enregistrée dans l’extension ?')) this.save({ key: '' }); };
      this.$('#again').onclick = async () => { if (chapter && confirm('Retraduire tout ce chapitre ? Il sera refacturé.')) { await chapter.forget(); leave(); retry(); tick(); } };
      this.$('#retry').onclick = () => { retry(); this.refresh(); };
      for (const [k, m] of Object.entries(MODELS)) {
        const b = document.createElement('button');
        b.className = 'pick'; b.dataset.k = k; b.type = 'button';
        b.innerHTML = '<i></i><span><b></b><small></small></span>';
        b.querySelector('b').textContent = m.label;
        b.querySelector('small').textContent = `${m.name} · environ ${m.guess} $ par chapitre`;
        b.onclick = () => this.save({ model: k });
        this.$('#picks').append(b);
      }
      // Un appui sur nos boutons ne doit pas déclencher ceux du site
      for (const t of ['click', 'pointerdown', 'pointerup', 'mousedown', 'mouseup', 'touchstart', 'touchend']) this.host.addEventListener(t, e => e.stopPropagation(), { passive: true });
      document.documentElement.append(this.host);
    },
    toggle(open) { this.open = open; this.refresh(); if (open) this.$('#sheet').scrollTop = 0; },
    askKey() {
      // Fenêtre du système plutôt qu'un champ dans la page : le site ne peut pas lire ce qu'on y colle
      const v = prompt('Colle ta clé API Claude (elle commence par sk-ant-) :');
      if (v === null) return;
      const key = v.replace(/\s+/g, '');
      if (!/^sk-ant-[\w-]{20,}$/.test(key)) return alert('Ça ne ressemble pas à une clé Claude complète. Elle commence par sk-ant-');
      this.save({ key });
    },
    async save(change) {
      const model = settings.model;
      Object.assign(settings, change);
      for (const k in change) await GM.setValue('reglage:' + k, change[k]);
      if (settings.model !== model) leave();
      if (chapter) for (const p of chapter.pages) if (p.svg) p.svg.style.visibility = settings.on ? '' : 'hidden';
      retry(); tick();
    },
    refresh() {
      if (!this.host) return;
      const set = !!(settings.key && MODELS[settings.model]), fab = this.$('#fab');
      this.host.style.display = chapter ? '' : 'none';
      if (!chapter) this.open = false;
      const state = !set ? 'new' : halt ? 'bad' : !settings.on ? 'off' : chapter && chapter.waiting ? 'busy' : 'ok';
      fab.className = state;
      this.$('#word').textContent = { new: 'Traduire en français', bad: '!', off: 'VO' }[state] || 'FR';
      fab.setAttribute('aria-label', { new: 'Traduire en français', bad: 'Problème de traduction', off: 'Traduction coupée' }[state] || 'Réglages de la traduction');
      this.$('#veil').hidden = this.$('#sheet').hidden = !this.open;
      if (!this.open) return;
      this.$('#on').checked = settings.on;
      this.$('#row').hidden = !set;
      for (const b of this.$('#picks').children) b.setAttribute('aria-pressed', b.dataset.k === settings.model);
      this.$('#key').textContent = settings.key ? 'Changer la clé' : 'Coller ma clé';
      this.$('#key').className = settings.key ? 'soft' : 'main';
      this.$('#drop').hidden = !settings.key;
      this.$('#have').textContent = settings.key ? `Enregistrée, se termine par ${settings.key.slice(-4)}.` : 'Elle se crée sur platform.claude.com, avec un peu de crédit sur le compte.';
      this.$('#bad').hidden = !(set && halt);
      if (halt) {
        this.$('#what').textContent = halt.message;
        this.$('#how').textContent = halt.detail === 'accès' ? 'Il manque sans doute une autorisation. Va dans Réglages > Apps > Safari > Extensions > Userscripts, mets « Tous les sites web » sur Autoriser, puis reviens ici.' : halt.detail === 'réseau' ? '' : `Détail : ${halt.detail}`;
      }
      const fails = chapter ? [...chapter.tiles.values()].filter(t => t.state === 'fail').length : 0;
      this.$('#info').hidden = this.$('#again').hidden = !set;
      if (chapter) this.$('#info').textContent = `Ce chapitre : ${chapter.count} texte${chapter.count > 1 ? 's' : ''} traduit${chapter.count > 1 ? 's' : ''}, ${dollars(chapter.saved ? chapter.saved.cost : 0)}.${fails ? ` ${fails} passage${fails > 1 ? 's' : ''} en échec.` : ''}`;
    },
  };

  const PANEL = `<style>
    :host { color-scheme: dark; }
    * { box-sizing: border-box; margin: 0; font-family: -apple-system, system-ui, sans-serif; -webkit-tap-highlight-color: transparent; }
    [hidden] { display: none !important; }
    button { font: inherit; border: 0; cursor: pointer; }
    #fab { position: fixed; right: 14px; bottom: calc(env(safe-area-inset-bottom, 0px) + 86px); height: 44px; min-width: 44px; padding: 0 12px; border-radius: 22px;
      background: rgba(20,21,26,.82); color: #fff; font-size: 14px; font-weight: 700; box-shadow: 0 2px 12px rgba(0,0,0,.45), inset 0 0 0 1px rgba(255,255,255,.18); }
    #fab.new { background: #fff; color: #111; padding: 0 18px; font-size: 15px; }
    #fab.off { color: #c3c6cf; } #fab.ok, #fab.off { opacity: .65; }
    #fab.bad { background: #c8321f; }
    #fab.busy::after { content: ''; position: absolute; inset: -3px; border-radius: 50%; border: 3px solid transparent; border-top-color: #fff; animation: turn .9s linear infinite; }
    @keyframes turn { to { transform: rotate(1turn); } }
    #veil { position: fixed; inset: 0; background: rgba(0,0,0,.55); }
    #sheet { position: fixed; left: 0; right: 0; bottom: 0; max-height: 86vh; overflow: auto; overscroll-behavior: contain; margin: 0 auto; max-width: 520px; padding: 18px 18px calc(env(safe-area-inset-bottom, 0px) + 20px);
      background: #17181d; color: #f3f3f5; border-radius: 20px 20px 0 0; font-size: 16px; line-height: 1.4; }
    header, #row { display: flex; align-items: center; justify-content: space-between; gap: 12px; }
    h2 { font-size: 20px; line-height: 1.25; }
    h3 { font-size: 13px; font-weight: 600; color: #a8abb5; margin: 22px 0 8px; }
    #close { background: #2a2c34; color: #fff; width: 36px; height: 36px; border-radius: 18px; font-size: 18px; flex: none; }
    #row { margin-top: 16px; }
    #on { appearance: none; -webkit-appearance: none; width: 51px; height: 31px; border-radius: 16px; background: #43454f; position: relative; flex: none; transition: background .15s; }
    #on::after { content: ''; position: absolute; left: 2px; top: 2px; width: 27px; height: 27px; border-radius: 50%; background: #fff; transition: transform .15s; }
    #on:checked { background: #34c759; } #on:checked::after { transform: translateX(20px); }
    .pick { display: flex; align-items: center; gap: 12px; width: 100%; text-align: left; padding: 11px 14px; background: #22242b; color: inherit; border-radius: 12px; margin-bottom: 6px; }
    .pick i { width: 20px; height: 20px; border-radius: 50%; border: 2px solid #6b6e7a; flex: none; }
    .pick[aria-pressed=true] { background: #2d3a55; } .pick[aria-pressed=true] i { border: 6px solid #7ea6ff; }
    .pick b { display: block; font-weight: 600; } small, .note { font-size: 13px; color: #b4b7c1; line-height: 1.4; }
    .keys { display: flex; gap: 8px; margin-top: 10px; }
    .main, .soft { min-height: 44px; padding: 0 18px; border-radius: 12px; font-weight: 600; }
    .main { background: #fff; color: #111; } .soft { background: #2a2c34; color: #fff; }
    a { color: #9dbbff; }
    #bad { margin-top: 16px; padding: 14px; border-radius: 12px; background: #3a1d19; } #bad p { margin-bottom: 8px; overflow-wrap: anywhere; } #how { color: #f0c9c2; font-size: 14px; }
    #info { margin-top: 20px; } #again { margin-top: 10px; } .note { margin-top: 18px; }
    :focus-visible { outline: 2px solid #9dbbff; outline-offset: 2px; }
    @media (prefers-reduced-motion: reduce) { #fab.busy::after { animation-duration: 3s; } }
  </style>
  <button id="fab" type="button"><span id="word"></span></button>
  <div id="veil" hidden></div>
  <section id="sheet" role="dialog" aria-label="Traduction française" hidden>
    <header><h2>Traduction française</h2><button id="close" type="button" aria-label="Fermer">✕</button></header>
    <div id="bad" role="alert"><p id="what"></p><p id="how"></p><button id="retry" class="soft" type="button">Réessayer</button></div>
    <label id="row"><span>Afficher la traduction</span><input id="on" type="checkbox"></label>
    <h3>Qualité</h3><div id="picks"></div>
    <h3>Clé API Claude</h3><p id="have"></p>
    <div class="keys"><button id="key" type="button"></button><button id="drop" class="soft" type="button">Supprimer</button></div>
    <p class="note"><a href="https://platform.claude.com/settings/keys" target="_blank" rel="noopener noreferrer">Ouvrir la page des clés</a></p>
    <p id="info"></p><button id="again" class="soft" type="button">Retraduire ce chapitre</button>
    <p class="note">Les images du chapitre sont envoyées à Anthropic pour être traduites. La clé reste dans l’extension : le site ne peut pas la lire.</p>
  </section>`;

  /* ======================================================================
   * 5. DÉMARRAGE
   * ==================================================================== */

  function tick() {
    if (!ui.host.isConnected) document.documentElement.append(ui.host);   // le site peut reconstruire toute la page
    scan();
    pump();
  }

  async function start() {
    for (const k in settings) settings[k] = await GM.getValue('reglage:' + k, settings[k]);
    await loadFont();
    ui.build();
    addEventListener('scroll', soon, { passive: true, capture: true });
    addEventListener('resize', soon);
    addEventListener('online', retry);
    document.addEventListener('visibilitychange', () => {
      if (document.hidden) { if (chapter) chapter.write(); }
      else if (halt && /accès|réseau/.test(halt.detail)) retry();   // de retour des Réglages, par exemple
      else soon();
    });
    // Le site change de chapitre sans recharger la page : on regarde régulièrement où on en est
    setInterval(() => { if (!document.hidden) tick(); }, 1000);
    tick();
  }

  // Comic Neue Bold, © 2014 The Comic Neue Project Authors (https://github.com/crozynski/comicneue),
  // sous licence SIL Open Font License 1.1 (texte complet : OFL.txt, https://scripts.sil.org/OFL).
  const FONT = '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';

  start();
})();
