// Tests du moteur, sur des planches fabriquées ici : node dev/test.js
'use strict';
const test = require('node:test');
const assert = require('node:assert');
const T = require('../traducteur-webtoon.user.js');

const W = 800;
const measure = t => [...t].length * 0.62;   // police fictive à chasse fixe

/** Une image RVBA qu'on remplit à la main. */
function sheet(h, shade = 255) {
  const px = new Uint8ClampedArray(W * h * 4).fill(shade);
  for (let i = 3; i < px.length; i += 4) px[i] = 255;
  const dot = (x, y, c) => { if (x >= 0 && x < W && y >= 0 && y < h) px.fill(c, (y * W + x) * 4, (y * W + x) * 4 + 3); };
  const rect = (x1, y1, x2, y2, c) => { for (let y = y1; y < y2; y++) for (let x = x1; x < x2; x++) dot(x, y, c); };
  /** Du « dessin » : des hachures irrégulières. */
  const art = (y1, y2) => { let s = 7; for (let y = y1; y < y2; y++) for (let x = 0; x < W; x += 5) { s = (s * 1103515245 + 12345) & 0x7fffffff; if (s % 3) rect(x, y, x + 3, y + 1, 40 + (s >> 8) % 160); } };
  /** Une bulle ovale blanche cerclée de noir. */
  const bubble = (cx, cy, rx, ry) => {
    for (let y = cy - ry; y <= cy + ry; y++) for (let x = cx - rx; x <= cx + rx; x++) {
      const d = Math.hypot((x - cx) / rx, (y - cy) / ry);
      if (d <= 1) dot(x, y, d > 1 - 4 / Math.min(rx, ry) ? 0 : 255);
    }
  };
  /** Des lignes de fausses lettres (deux jambages et une barre). Renvoie leur boîte. */
  const words = (cx, y, lines) => {
    let left = W, right = 0;
    lines.forEach((n, i) => {
      const x0 = Math.round(cx - n * 11), top = y + i * 40;
      for (let k = 0; k < n; k++) { const x = x0 + k * 22; rect(x, top, x + 4, top + 26, 0); rect(x + 12, top, x + 16, top + 26, 0); rect(x, top + 11, x + 16, top + 15, 0); }
      left = Math.min(left, x0); right = Math.max(right, x0 + n * 22 - 6);
    });
    return [left, y, right, y + (lines.length - 1) * 40 + 26];
  };
  return { px, h, art, bubble, words };
}
const planOf = s => T.planImage(T.rowActivity(s.px, W, s.h), s.h);

test('la découpe couvre tout le chapitre, sans tuile trop grande pour Claude', () => {
  const a = sheet(5000), b = sheet(5000), c = sheet(1300);
  a.art(100, 1500); a.art(1600, 4700); b.art(0, 5000); c.art(300, 900);
  const plans = [a, b, c].map(planOf), tiles = [];
  for (let k = -1; k < 3; k++) { if (k >= 0) tiles.push(...T.innerTiles(plans, k)); const j = T.jointTile(plans, k); if (j) tiles.push(j); }
  for (const t of tiles) assert.ok(t.h <= 2576, `tuile ${t.id} : ${t.h} px`);
  [[a, 100, 1500], [a, 1600, 4700], [b, 0, 5000], [c, 300, 900]].forEach(([s, y1, y2]) => {
    const k = [a, b, c].indexOf(s);
    for (let y = y1; y < y2; y += 10) assert.ok(tiles.some(t => t.segs.some(g => g.k === k && y >= g.sy && y < g.sy + g.h)), `image ${k}, ligne ${y} oubliée`);
  });
  for (const p of plans) for (const q of p.cuts) if (q.safe) assert.ok(p.bands.some(([s, e]) => q.y >= s && q.y <= e), 'coupe « sûre » hors d’une zone vide');
});

test('une bulle coupée entre deux images est relue entière, et placée une seule fois', () => {
  const a = sheet(5000), b = sheet(5000);
  a.art(200, 4600); b.art(400, 4800);
  a.bubble(400, 5000, 180, 120); b.bubble(400, 0, 180, 120);
  const plans = [a, b].map(planOf), truth = [300, 4960, 500, 5040];
  const tiles = [...T.innerTiles(plans, 0), ...T.innerTiles(plans, 1), T.jointTile(plans, -1), T.jointTile(plans, 0), T.jointTile(plans, 1)].filter(Boolean), hits = [];
  for (const t of tiles) {
    const at = y => { const k = y >= 5000 ? 1 : 0, v = y - k * 5000, g = t.segs.find(s => s.k === k && v >= s.sy && v < s.sy + s.h); return g && g.ty + v - g.sy; };
    const y1 = at(truth[1]), y2 = at(truth[3]);
    if (y1 !== undefined && y2 !== undefined) hits.push(...T.placeBlocks(t, [{ texte: 'HI', fr: 'Salut', boite: [300, y1, 500, y2] }], plans, W));
  }
  assert.equal(hits.length, 1);
  assert.equal(hits[0].k, 0);
  hits[0].box.forEach((v, i) => assert.ok(Math.abs(v - truth[i]) <= 1, `${hits[0].box}`));
});

test('les lettres sont retrouvées et effacées même si la position annoncée est fausse', () => {
  for (const [dx, dy] of [[0, 0], [22, -18], [-25, 20], [15, 25]]) {
    const s = sheet(600); s.art(0, 600); s.bubble(400, 300, 220, 130);
    const box = s.words(400, 265, [9, 7]), off = [box[0] + dx, box[1] + dy, box[2] + dx, box[3] + dy];
    const found = T.findLetters(s.px, W, 600, off, []);
    assert.ok(found, `rien trouvé pour un décalage de ${dx}, ${dy}`);
    found.box.forEach((v, i) => assert.ok(Math.abs(v - box[i]) <= 4, `${found.box} au lieu de ${box}`));
    const r = T.renderBlock(s.px, W, 600, { src: 'HOW COULD YOU', fr: 'Comment as-tu pu faire ça ?' }, off, [], found, measure);
    const after = s.px.slice();
    for (let y = 0; y < r.patch.h; y++) for (let x = 0; x < r.patch.w; x++) {
      const p = (y * r.patch.w + x) * 4, q = ((y + r.patch.y) * W + x + r.patch.x) * 4, a = r.patch.data[p + 3] / 255;
      for (let c = 0; c < 3; c++) after[q + c] = r.patch.data[p + c] * a + after[q + c] * (1 - a);
    }
    for (let y = box[1] - 4; y < box[3] + 4; y++) for (let x = box[0] - 4; x < box[2] + 4; x++) assert.ok(after[(y * W + x) * 4] > 245, `reste d’encre en ${x}, ${y}`);
    for (let x = 0; x < W; x++) assert.equal(after[(300 * W + x) * 4] < 60, s.px[(300 * W + x) * 4] < 60 && !(x >= box[0] && x < box[2]), `contour abîmé en ${x}`);
  }
});

test('le français tient dans la bulle, en capitales comme l’original', () => {
  const s = sheet(600); s.art(0, 600); s.bubble(400, 300, 220, 130);
  const box = s.words(400, 265, [9, 7]), found = T.findLetters(s.px, W, 600, box, []);
  const { fit } = T.renderBlock(s.px, W, 600, { src: 'HOW COULD YOU', fr: 'Comment as-tu pu les laisser faire ça ?' }, box, [], found, measure);
  assert.equal(fit.lines.map(l => l.t).join(' ').replace(/- /g, '-'), 'COMMENT AS-TU PU LES LAISSER FAIRE ÇA\u00a0?');
  for (const l of fit.lines) for (const y of [l.y - fit.size * 0.67, l.y]) for (const side of [-1, 1]) {
    const x = l.x + side * measure(l.t) * fit.size * fit.sx / 2;
    assert.ok(Math.hypot((x - 400) / 220, (y - 300) / 130) < 1, `« ${l.t} » dépasse`);
  }
});

test('un cri identique garde son dessin d’origine', () => {
  const s = sheet(600); s.bubble(400, 300, 220, 130);
  const box = s.words(400, 280, [6]);
  assert.equal(T.renderBlock(s.px, W, 600, { src: 'KAZUHA!!', fr: 'Kazuha !!' }, box, [], T.findLetters(s.px, W, 600, box, []), measure), null);
});

test('typographie française', () => {
  assert.equal(T.typography("Qu'est-ce que c'est ?!", 'WHAT IS THIS?!'), 'QU’EST-CE QUE C’EST\u00a0?!');
  assert.equal(T.typography('Là-bas... !', 'Over there...!'), 'Là-bas…!');
  assert.equal(T.typography('« Allez : viens »', 'Come on'), '«\u00a0Allez\u00a0: viens\u00a0»');
  assert.equal(T.typography('?!', '?!'), '?!');
});
